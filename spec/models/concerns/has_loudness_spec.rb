require "rails_helper"

RSpec.describe HasLoudness do
  let(:track) { create(:track) }
  let(:source) { Rails.root.join("tmp/spec/loudness/tone_minus20.mp3") }

  before do
    FileUtils.mkdir_p(source.dirname)
    unless File.exist?(source)
      system(
        "ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i",
        "sine=frequency=440:duration=10,volume=-20dB", "-ac", "2", "-b:a", "128k", source.to_s,
        exception: true
      )
    end
    track.mp3_audio.attach(io: File.open(source), filename: "audio.mp3", content_type: "audio/mpeg")
  end

  describe "#measure_loudness!" do
    it "stores the measured loudness" do
      track.measure_loudness!
      expect(track.reload.loudness_lufs).to be_within(1.0).of(LoudnessMeter.call(source).integrated_lufs)
    end

    it "stores true peak, range and short-term max" do
      track.measure_loudness!
      expect(track.reload).to have_attributes(
        true_peak_db: be_present, loudness_range_lu: be_present, max_short_term_lufs: be_present
      )
    end

    it "skips tracks without audio" do
      track.update!(audio_status: "missing")
      expect(track.measure_loudness!).to be_nil
    end
  end

  describe "when new audio is processed" do
    before do
      allow(WaveformImageService).to receive(:call)
      allow(Id3TagService).to receive(:call)
      track.update_columns(loudness_lufs: -20.0, true_peak_db: -1.0)
    end

    it "measures the new audio" do
      track.update_columns(loudness_lufs: -99.0)
      track.process_mp3_audio
      expect(track.reload.loudness_lufs).to be_within(1.0).of(LoudnessMeter.call(source).integrated_lufs)
    end

    it "clears loudness and keeps going when the audio cannot be measured" do
      allow(LoudnessMeter).to receive(:call).and_raise(LoudnessMeter::Error, "bad")
      expect { track.process_mp3_audio }.not_to raise_error
      expect(track.reload.loudness_lufs).to be_nil
    end
  end

  describe "#apply_loudness_gain!" do
    let(:backup_dir) { Rails.root.join("tmp/spec/loudness_backups") }
    let!(:old_blob) { track.mp3_audio.blob }

    before do
      FileUtils.rm_rf(backup_dir)
      allow(WaveformImageService).to receive(:call)
      allow(Id3TagService).to receive(:call)
      track.measure_loudness!
    end

    after { FileUtils.rm_rf(backup_dir) }

    it "attaches a new blob" do
      track.apply_loudness_gain!(gain_db: 3.0, method: :lossless)
      expect(track.reload.mp3_audio.blob).not_to eq(old_blob)
    end

    it "remeasures the new audio" do
      before_lufs = track.loudness_lufs
      track.apply_loudness_gain!(gain_db: 3.0, method: :lossless)
      expect(track.reload.loudness_lufs).to be_within(0.3).of(before_lufs + 3.0)
    end

    it "keeps the old blob so its URL still serves and stamps it superseded" do
      track.apply_loudness_gain!(gain_db: 3.0, method: :lossless)
      expect(old_blob.reload.metadata["superseded_at"]).to be_present
    end

    it "returns the track with fresh loudness" do
      result = track.apply_loudness_gain!(gain_db: 3.0, method: :lossless)
      expect(result).to eq(track)
      expect(result.loudness_lufs).to be_present
    end

    it "records the applied gain and method" do
      track.apply_loudness_gain!(gain_db: -1.5, method: :lossless)
      expect(track.reload).to have_attributes(loudness_gain_db: -1.5, loudness_gain_method: "lossless")
    end

    it "moves updated_at forward so API consumers see the change" do
      track.update_columns(updated_at: 1.year.ago)
      track.apply_loudness_gain!(gain_db: 3.0, method: :lossless)
      expect(track.reload.updated_at).to be > 1.minute.ago
    end

    it "copies the original to the backup directory" do
      track.apply_loudness_gain!(gain_db: 4.0, method: :limiter, backup_dir:)
      expect(Dir.glob(backup_dir.join("*_#{old_blob.key}.mp3")).size).to eq(1)
    end

    it "leaves the track untouched when the gain cannot be applied" do
      expect { track.apply_loudness_gain!(gain_db: 2.0, method: :lossless) }.to raise_error(LoudnessGain::Error)
      expect(track.reload.mp3_audio.blob).to eq(old_blob)
    end
  end
end
