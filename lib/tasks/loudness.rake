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
