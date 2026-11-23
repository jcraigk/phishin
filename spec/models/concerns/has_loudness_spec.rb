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

    it "clears the stale measurement" do
      track.process_mp3_audio
      expect(track.reload).to have_attributes(loudness_lufs: nil, true_peak_db: nil)
    end
  end
end
