class LoudnessPlan
  LIMITER_DEVIATION_LU = 4.0

  Adjustment = Data.define(:show_id, :date, :deviation_lu, :gain_db, :method)

  def self.call(report) = new(report).call

  def initialize(report)
    @report = report
  end

  def call
    candidates = @report.shows.select { it.flagged? && fully_measured?(it) }
    adjusted = adjusted_show_ids(candidates)
    candidates.reject { adjusted.include?(it.show_id) }.filter_map { adjustment_for(it) }.sort_by(&:date)
  end

  private

  def fully_measured?(row) = row.tracks_measured == row.tracks_total

  def adjusted_show_ids(rows)
    Track.where(show_id: rows.map(&:show_id)).where.not(loudness_gain_db: nil).distinct.pluck(:show_id).to_set
  end

  def adjustment_for(row)
    gain_db, method = gain_and_method(row)
    return if gain_db.zero?
    Adjustment.new(show_id: row.show_id, date: row.date, deviation_lu: row.deviation_lu, gain_db:, method:)
  end

  def gain_and_method(row)
    if row.wanted_gain_db.negative? || headroom_allows_full_steps?(row)
      [ row.lossless_gain_db, :lossless ]
    elsif row.deviation_lu <= -LIMITER_DEVIATION_LU
      [ row.wanted_gain_db, :limiter ]
    else
      [ row.lossless_gain_db, :lossless ]
    end
  end

  def headroom_allows_full_steps?(row)
    row.lossless_gain_db == LoudnessReport.whole_steps_db(row.wanted_gain_db)
  end
end
