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

  def refresh_loudness
    measure_loudness!
  rescue LoudnessMeter::Error, ActiveStorage::FileNotFoundError => e
    clear_loudness!
    Rails.logger.warn("Loudness not measured for track #{id}: #{e.message}")
    nil
  end

  def apply_loudness_gain!(gain_db:, method:, backup_dir: nil)
    raise ArgumentError, "Track #{id} has no audio" if missing_audio?
    previous_gain = loudness_gain_db.to_f
    old_blob = mp3_audio.blob
    Dir.mktmpdir("loudness") do |dir|
      output = File.join(dir, "adjusted.mp3")
      with_mp3_path do |path|
        back_up_mp3(path, backup_dir, old_blob) if backup_dir
        LoudnessGain.call(source: path, destination: output, gain_db:, method:)
      end
      swap_mp3_blob(output)
    end
    old_blob.update!(metadata: old_blob.metadata.merge("superseded_at" => Time.current.iso8601))
    reload.process_mp3_audio
    update_columns(loudness_gain_db: (previous_gain + gain_db).round(1), loudness_gain_method: method.to_s)
    touch
    reload
  end

  private

  def back_up_mp3(path, dir, blob)
    FileUtils.mkdir_p(dir)
    FileUtils.cp(path, File.join(dir, "#{show.date}_#{format('%02d', position)}_#{slug}_#{blob.key}.mp3"))
  end

  def swap_mp3_blob(path)
    blob = File.open(path, "rb") do |file|
      ActiveStorage::Blob.create_and_upload!(io: file, filename: friendly_filename, content_type: "audio/mpeg")
    end
    mp3_audio_attachment.update!(blob:)
  end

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
