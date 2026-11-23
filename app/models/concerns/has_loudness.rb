module HasLoudness
  extend ActiveSupport::Concern

  LOUDNESS_COLUMNS = %i[loudness_lufs loudness_range_lu true_peak_db max_short_term_lufs].freeze

  included do
    scope :loudness_measured, -> { where.not(loudness_lufs: nil) }
    scope :loudness_unmeasured, -> { where(loudness_lufs: nil) }
  end

  def measure_loudness!
    return if missing_audio?
    result = with_mp3_path { LoudnessMeter.call(it) }
    update_columns(
      loudness_lufs: result.integrated_lufs,
      loudness_range_lu: result.range_lu,
      true_peak_db: result.true_peak_db,
      max_short_term_lufs: result.max_short_term_lufs
    )
    result
  end

  def clear_loudness!
    update_columns(LOUDNESS_COLUMNS.index_with(nil))
  end

  private

  def with_mp3_path
    blob = mp3_audio.blob
    service = blob.service
    if service.respond_to?(:path_for) && File.exist?(path = service.path_for(blob.key))
      yield path
    else
      blob.open { yield it.path }
    end
  end
end
