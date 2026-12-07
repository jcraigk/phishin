class LoudnessReport
  SHOW_DEVIATION_LU = 3.0
  TRACK_DEVIATION_LU = 6.0
  BURST_LU = 12.0
  PEAK_CEILING_DB = -1.0
  GAIN_STEP_DB = 1.5

  ShowRow = Data.define(
    :show_id, :date, :lufs, :true_peak_db, :deviation_lu, :wanted_gain_db, :lossless_gain_db,
    :tracks_measured, :tracks_total
  ) do
    def flagged? = deviation_lu.abs >= SHOW_DEVIATION_LU
  end

  TrackRow = Data.define(:date, :position, :title, :lufs, :max_short_term_lufs, :deviation_lu, :burst_lu) do
    def flagged?
      deviation_lu.abs >= TRACK_DEVIATION_LU || (burst_lu.present? && burst_lu >= BURST_LU)
    end
  end

  Result = Data.define(:reference_lufs, :shows, :tracks)

  def self.call(show_ids: nil, reference_lufs: nil) = new(show_ids:, reference_lufs:).call

  def self.combined_lufs(pairs)
    total = pairs.sum { |duration, _| duration }
    return nil if total.zero?
    power = pairs.sum { |duration, lufs| duration * (10**(lufs / 10.0)) }
    (10 * Math.log10(power / total)).round(1)
  end

  def self.lossless_gain_db(wanted_gain_db, true_peak_db)
    gain = wanted_gain_db.positive? ? [ wanted_gain_db, PEAK_CEILING_DB - true_peak_db ].min.clamp(0.0..) : wanted_gain_db
    whole_steps_db(gain)
  end

  def self.whole_steps_db(gain_db)
    steps = (gain_db.abs / GAIN_STEP_DB).floor
    return 0.0 if steps.zero?
    (steps * GAIN_STEP_DB * (gain_db.negative? ? -1 : 1)).round(1)
  end

  def initialize(show_ids: nil, reference_lufs: nil)
    @show_ids = show_ids
    @reference_lufs = reference_lufs
  end

  def call
    reference = @reference_lufs || median(show_loudness.values.map { it[:lufs] })
    return Result.new(reference_lufs: nil, shows: [], tracks: []) if reference.nil?

    rows = show_loudness.slice(*selected_show_ids).map { |show_id, stats| show_row(show_id, stats, reference) }
    Result.new(
      reference_lufs: reference,
      shows: rows.sort_by(&:deviation_lu),
      tracks: track_rows(rows.index_by(&:date))
    )
  end

  private

  def tracks
    @tracks ||= tracks_scope.joins(:show).loudness_measured
                     .where.not(duration: 0)
                     .pluck(:show_id, "shows.date", :position, :title, :duration,
                            :loudness_lufs, :true_peak_db, :max_short_term_lufs)
                     .map { |row| %i[show_id date position title duration lufs peak max_st].zip(row).to_h }
  end

  def tracks_scope
    scope = Track.with_audio
    @reference_lufs && @show_ids ? scope.where(show_id: @show_ids) : scope
  end

  def show_loudness
    @show_loudness ||= tracks.group_by { it[:show_id] }.transform_values do |rows|
      {
        date: rows.first[:date],
        lufs: self.class.combined_lufs(rows.map { [ it[:duration], it[:lufs] ] }),
        peak: rows.filter_map { it[:peak] }.max,
        measured: rows.size
      }
    end
  end

  def selected_show_ids
    @show_ids || show_loudness.keys
  end

  def track_totals
    @track_totals ||= Track.with_audio.where(show_id: selected_show_ids).group(:show_id).count
  end

  def show_row(show_id, stats, reference)
    wanted = (reference - stats[:lufs]).round(1)
    ShowRow.new(
      show_id:,
      date: stats[:date],
      lufs: stats[:lufs],
      true_peak_db: stats[:peak],
      deviation_lu: (stats[:lufs] - reference).round(1),
      wanted_gain_db: wanted,
      lossless_gain_db: stats[:peak] ? self.class.lossless_gain_db(wanted, stats[:peak]) : 0.0,
      tracks_measured: stats[:measured],
      tracks_total: track_totals.fetch(show_id, 0)
    )
  end

  def track_rows(shows_by_date)
    tracks.filter_map do |track|
      show = shows_by_date[track[:date]] or next
      TrackRow.new(
        date: track[:date],
        position: track[:position],
        title: track[:title],
        lufs: track[:lufs],
        max_short_term_lufs: track[:max_st],
        deviation_lu: (track[:lufs] - show.lufs).round(1),
        burst_lu: track[:max_st] && (track[:max_st] - show.lufs).round(1)
      )
    end.sort_by { [ it.date, it.position ] }
  end

  def median(values)
    return nil if values.empty?
    sorted = values.sort
    mid = sorted.size / 2
    (sorted.size.odd? ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2.0).round(1)
  end
end
