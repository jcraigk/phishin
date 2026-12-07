class LoudnessCheck
  REFERENCE_CACHE_KEY = "loudness/reference".freeze

  Fix = Data.define(:gain_db, :method)

  Result = Data.define(
    :lufs, :reference_lufs, :deviation_lu, :true_peak_db, :tracks_measured, :tracks_total, :fix
  ) do
    def flagged? = deviation_lu.present? && deviation_lu.abs >= LoudnessReport::SHOW_DEVIATION_LU

    def fully_measured? = tracks_measured == tracks_total

    def as_json(*)
      {
        "lufs" => lufs, "reference_lufs" => reference_lufs, "deviation_lu" => deviation_lu,
        "true_peak_db" => true_peak_db, "tracks_measured" => tracks_measured, "tracks_total" => tracks_total,
        "flagged" => flagged?, "fix" => fix && { "gain_db" => fix.gain_db, "method" => fix.method.to_s }
      }
    end
  end

  def self.call(show) = new(show).call

  def self.reference_lufs
    Rails.cache.fetch(REFERENCE_CACHE_KEY, expires_in: 1.day) { LoudnessReport.call.reference_lufs }
  end

  def initialize(show)
    @show = show
  end

  def call
    reference = self.class.reference_lufs
    row = reference && LoudnessReport.call(show_ids: [ @show.id ], reference_lufs: reference).shows.first
    return unmeasured(reference) if row.nil?

    result = Result.new(
      lufs: row.lufs, reference_lufs: reference, deviation_lu: row.deviation_lu, true_peak_db: row.true_peak_db,
      tracks_measured: row.tracks_measured, tracks_total: row.tracks_total, fix: nil
    )
    result.with(fix: fix_for(row, result))
  end

  private

  def fix_for(row, result)
    return unless result.flagged? && result.fully_measured?
    gain_db, method = LoudnessPlan.fix_for(row)
    Fix.new(gain_db:, method:) if gain_db
  end

  def unmeasured(reference)
    Result.new(
      lufs: nil, reference_lufs: reference, deviation_lu: nil, true_peak_db: nil,
      tracks_measured: 0, tracks_total: @show.tracks.with_audio.count, fix: nil
    )
  end
end
