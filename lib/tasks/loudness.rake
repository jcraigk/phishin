module LoudnessTask
  def self.shows
    scope = Show.order(:date)
    scope = scope.where(date: ENV["DATES"].split(",").map(&:strip)) if ENV["DATES"].present?
    scope = scope.where(date: ENV["START"]..) if ENV["START"].present?
    scope = scope.where(date: ..ENV["END"]) if ENV["END"].present?
    scope
  end

  def self.filtered? = ENV.values_at("DATES", "START", "END").any?(&:present?)

  def self.fmt(value, width = 6)
    value.nil? ? "-".rjust(width) : format("%#{width}.1f", value)
  end

  def self.adjustments
    show_ids = filtered? ? shows.pluck(:id) : nil
    plan = LoudnessPlan.call(LoudnessReport.call(show_ids:))
    excluded = ENV["EXCLUDE"].to_s.split(",").map(&:strip)
    plan = plan.reject { excluded.include?(it.date.to_s) }
    plan = plan.select { it.method.to_s == ENV["METHOD"] } if ENV["METHOD"].present?
    ENV["LIMIT"].present? ? plan.first(ENV["LIMIT"].to_i) : plan
  end

  def self.tracks_for(adjustment)
    Track.with_audio.where(show_id: adjustment.show_id).includes(:show, mp3_audio_attachment: :blob).order(:position)
  end
end

namespace :loudness do
  desc "Measure EBU R128 loudness of track audio (DATES=a,b START= END= FORCE=1 THREADS=n)"
  task measure: :environment do
    tracks = Track.with_audio.where(show: LoudnessTask.shows).joins(:show).order("shows.date", :position)
    tracks = tracks.loudness_unmeasured unless ENV["FORCE"].present?
    ids = tracks.pluck(:id)
    total = ids.size
    threads = ENV.fetch("THREADS", "1").to_i.clamp(1, 16)
    puts "Measuring #{total} tracks with #{threads} thread(s)"

    queue = Queue.new
    ids.each { queue << it }
    queue.close
    done = 0
    failures = []
    lock = Mutex.new

    workers = Array.new(threads) do
      Thread.new do
        while (id = queue.pop)
          Rails.application.executor.wrap do
            track = Track.includes(:show).find(id)
            begin
              result = track.measure_loudness!
              line = "#{track.show.date} #{track.position.to_s.rjust(2)} " \
                     "I=#{LoudnessTask.fmt(result&.integrated_lufs)} " \
                     "TP=#{LoudnessTask.fmt(result&.true_peak_db)} " \
                     "Smax=#{LoudnessTask.fmt(result&.max_short_term_lufs)}  #{track.title}"
            rescue LoudnessMeter::Error, ActiveStorage::FileNotFoundError => e
              lock.synchronize { failures << "#{track.show.date} ##{track.position} #{track.title}: #{e.message}" }
              line = "#{track.show.date} #{track.position.to_s.rjust(2)} FAILED #{track.title}"
            end
            lock.synchronize { puts "[#{done += 1}/#{total}] #{line}" }
          end
        end
      end
    end
    workers.each(&:join)

    puts "Done: #{total - failures.size} measured, #{failures.size} failed"
    failures.each { puts "  #{it}" }
  end

  desc "Plan loudness fixes as a dated schedule CSV (START_DATE= CSV=path DAILY_GB=20 DATES= START= END= " \
       "EXCLUDE= METHOD= LIMIT=)"
  task schedule: :environment do
    abort "START_DATE is required (first batch day, Pacific time)" if ENV["START_DATE"].blank?
    abort "CSV is required (where to write the schedule)" if ENV["CSV"].blank?
    sized = LoudnessTask.adjustments.map do |adj|
      [ adj, LoudnessTask.tracks_for(adj).sum { it.mp3_audio.blob.byte_size } ]
    end
    entries = LoudnessSchedule.call(
      sized, start_date: Date.parse(ENV["START_DATE"]),
             daily_bytes: (ENV.fetch("DAILY_GB", "20").to_f * 1_000_000_000).to_i
    )

    require "csv"
    tracks = 0
    CSV.open(ENV["CSV"], "w") do |csv|
      csv << %w[scheduled_date track_id show_date position title method gain_db old_mp3_url old_url_works_through]
      entries.each do |entry|
        adj = entry.adjustment
        LoudnessTask.tracks_for(adj).each do |track|
          tracks += 1
          csv << [ entry.day, track.id, adj.date, track.position, track.title, adj.method, adj.gain_db,
                   track.mp3_url, entry.old_url_works_through ]
        end
      end
    end

    puts "  day          shows  lossless  limiter      GB"
    entries.group_by(&:day).each do |day, group|
      methods = group.map { it.adjustment.method }
      puts "  #{day}  #{group.size.to_s.rjust(5)}  #{methods.count(:lossless).to_s.rjust(8)}  " \
           "#{methods.count(:limiter).to_s.rjust(7)}  #{format('%6.1f', group.sum(&:bytes) / 1e9)}"
    end
    puts "#{entries.size} shows, #{tracks} tracks, #{format('%.1f', entries.sum(&:bytes) / 1e9)} GB " \
         "over #{entries.map(&:day).uniq.size} days. Wrote #{ENV['CSV']}"
  end

  desc "Apply one day of a loudness schedule (SCHEDULE=path DAY=today APPLY=1 THREADS= BACKUP_DIR= FORCE=1)"
  task apply: :environment do
    abort "SCHEDULE is required (CSV from rails loudness:schedule)" if ENV["SCHEDULE"].blank?
    require "csv"
    day = ENV["DAY"].present? ? Date.parse(ENV["DAY"]) : LoudnessSchedule.today
    apply = ENV["APPLY"] == "1"
    if apply && day != LoudnessSchedule.today && ENV["FORCE"] != "1"
      abort "#{day} is not today in Pacific time; the schedule promised old URLs by date. Set FORCE=1 to run anyway."
    end
    rows = CSV.read(ENV["SCHEDULE"], headers: true).select { it["scheduled_date"] == day.to_s }
    backup_dir = ENV["BACKUP_DIR"].presence
    if apply && backup_dir.nil? && rows.any? { it["method"] == "limiter" }
      abort "BACKUP_DIR is required when re-encoding (limiter); originals are kept there"
    end

    tracks = Track.includes(:show, mp3_audio_attachment: :blob).where(id: rows.map { it["track_id"] }).index_by(&:id)
    work, skipped = rows.partition do |row|
      track = tracks[row["track_id"].to_i]
      track && track.loudness_gain_db.nil? && track.mp3_url == row["old_mp3_url"]
    end
    puts "#{day}: #{work.size} tracks to adjust, #{skipped.size} skipped (already adjusted, removed or audio changed)"
    skipped.each { puts "  skipped #{it['show_date']} ##{it['position']} #{it['title']}" }
    next puts("Dry run. Set APPLY=1 to rewrite audio.") unless apply

    threads = ENV.fetch("THREADS", "1").to_i.clamp(1, 8)
    queue = Queue.new
    work.each { queue << it }
    queue.close
    done = 0
    failures = []
    lock = Mutex.new
    Array.new(threads) do
      Thread.new do
        while (row = queue.pop)
          Rails.application.executor.wrap do
            track = Track.includes(:show).find(row["track_id"])
            gain_db = row["gain_db"].to_f
            method = row["method"].to_sym
            before = track.loudness_lufs
            begin
              result = track.apply_loudness_gain!(
                gain_db:, method:, backup_dir: (backup_dir if method == :limiter)
              )
              line = "#{LoudnessTask.fmt(before)} to #{LoudnessTask.fmt(result&.integrated_lufs)} " \
                     "TP=#{LoudnessTask.fmt(result&.true_peak_db)}"
            rescue StandardError => e
              lock.synchronize do
                failures << "#{track.show.date} ##{track.position} #{track.title}: #{e.message}\n" \
                            "    Track.find(#{track.id}).apply_loudness_gain!(gain_db: #{gain_db}, method: :#{method})"
              end
              line = "FAILED"
            end
            lock.synchronize do
              puts "[#{done += 1}/#{work.size}] #{track.show.date} #{track.position.to_s.rjust(2)} " \
                   "#{method} #{LoudnessTask.fmt(gain_db, 5)} #{line}  #{track.title}"
            end
          end
        end
      end
    end.each(&:join)
    Rails.cache.clear
    puts "Done: #{work.size - failures.size} adjusted, #{failures.size} failed"
    failures.each { puts "  #{it}" }
  end

  desc "Report shows and tracks whose loudness stands out (DATES=a,b START= END= ALL=1)"
  task report: :environment do
    show_ids = LoudnessTask.filtered? ? LoudnessTask.shows.pluck(:id) : nil
    report = LoudnessReport.call(show_ids:)
    abort "No measured tracks. Run rails loudness:measure first." if report.reference_lufs.nil?

    all = ENV["ALL"].present?
    shows = all ? report.shows : report.shows.select(&:flagged?)
    tracks = all ? report.tracks : report.tracks.select(&:flagged?)
    fmt = LoudnessTask.method(:fmt)

    puts "Reference (median show loudness): #{report.reference_lufs} LUFS"
    puts "Shows #{all ? '' : "#{LoudnessReport::SHOW_DEVIATION_LU}+ LU off reference "}(#{shows.size}):"
    puts "  date          LUFS   dev   peak   want  lossless  tracks"
    shows.each do |row|
      puts "  #{row.date}  #{fmt.(row.lufs)} #{fmt.(row.deviation_lu, 5)} #{fmt.(row.true_peak_db)} " \
           "#{fmt.(row.wanted_gain_db)} #{fmt.(row.lossless_gain_db, 9)}  #{row.tracks_measured}/#{row.tracks_total}"
    end

    puts
    puts "Tracks #{all ? '' : "off their show by #{LoudnessReport::TRACK_DEVIATION_LU}+ LU " \
                             "or bursting #{LoudnessReport::BURST_LU}+ LU over it "}(#{tracks.size}):"
    puts "  date        pos   LUFS   dev  burst  title"
    tracks.each do |row|
      puts "  #{row.date}  #{row.position.to_s.rjust(3)} #{fmt.(row.lufs)} #{fmt.(row.deviation_lu, 5)} " \
           "#{fmt.(row.burst_lu)}  #{row.title}"
    end
  end
end
