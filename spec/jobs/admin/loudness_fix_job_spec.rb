require "rails_helper"

RSpec.describe Admin::LoudnessFixJob do
  let(:show) { create(:show, date: "1990-12-02") }
  let(:admin_job) { create(:admin_job, kind: "loudness_fix", show:) }
  let(:source) { build_tone(Rails.root.join("tmp/spec/loudness/tone_minus20.mp3")) }
  let(:backup_dir) { Rails.root.join("tmp/spec/loudness_fix_backups") }
  let!(:first) { audio_track(1) }
  let!(:second) { audio_track(2) }
  let!(:gone) { create(:track, show:, position: 3, audio_status: "missing") }

  def build_tone(path)
    return path if File.exist?(path)
    FileUtils.mkdir_p(path.dirname)
    system(
      "ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i",
      "sine=frequency=440:duration=10,volume=-20dB", "-ac", "2", "-b:a", "128k", path.to_s,
      exception: true
    )
    path
  end

  def audio_track(position)
    track = create(:track, show:, position:)
    track.mp3_audio.attach(io: File.open(source), filename: "audio.mp3", content_type: "audio/mpeg")
    track
  end

  def check_with(fix)
    LoudnessCheck::Result.new(
      lufs: -12.0, reference_lufs: -16.7, deviation_lu: 4.7, true_peak_db: -0.5,
      tracks_measured: 2, tracks_total: 2, fix:
    )
  end

  def perform = described_class.new.perform(show.id, admin_job.id)

  before do
    FileUtils.rm_rf(backup_dir)
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with("LOUDNESS_BACKUP_DIR", nil).and_return(backup_dir.to_s)
    allow(WaveformImageService).to receive(:call)
    allow(Id3TagService).to receive(:call)
    allow(Rails.cache).to receive(:clear)
  end

  after { FileUtils.rm_rf(backup_dir) }

  context "with a lossless fix" do
    before do
      allow(LoudnessCheck).to receive(:call).and_return(check_with(LoudnessCheck::Fix.new(gain_db: -4.5, method: :lossless)))
    end

    it "applies the fix to each track with audio" do
      perform
      expect([ first, second, gone ].map { it.reload.loudness_gain_db }).to eq([ -4.5, -4.5, nil ])
    end

    it "makes no backup" do
      perform
      expect(Dir.exist?(backup_dir)).to be(false)
    end

    it "completes with a summary and clears the cache" do
      perform
      expect(admin_job.reload).to have_attributes(status: "done", message: "Applied -4.5 dB (lossless) to 2 tracks")
      expect(Rails.cache).to have_received(:clear)
    end
  end

  context "with a limiter fix" do
    before do
      allow(LoudnessCheck).to receive(:call).and_return(check_with(LoudnessCheck::Fix.new(gain_db: 3.0, method: :limiter)))
    end

    it "backs up each original" do
      perform
      expect(Dir.glob(backup_dir.join("*.mp3")).size).to eq(2)
    end
  end

  context "when there is nothing to fix" do
    before { allow(LoudnessCheck).to receive(:call).and_return(check_with(nil)) }

    it "fails the admin job and leaves the audio alone" do
      expect { perform }.to raise_error(described_class::Error)
      expect([ admin_job.reload.message, first.reload.loudness_gain_db ])
        .to eq([ "Nothing to fix: loudness is within range", nil ])
    end
  end

  it "is never retried, so a retry cannot stack gain on tracks already adjusted" do
    expect(described_class.get_sidekiq_options["retry"]).to eq(0)
  end

  context "when a track fails partway through" do
    before do
      allow(LoudnessCheck).to receive(:call).and_return(check_with(LoudnessCheck::Fix.new(gain_db: -4.5, method: :lossless)))
      allow(LoudnessGain).to receive(:call).and_call_original
      allow(LoudnessGain).to receive(:call).with(hash_including(source: satisfy { |path| second_path?(path) }))
                                           .and_raise(LoudnessGain::Error, "boom")
    end

    def second_path?(path)
      path.to_s.include?(second.reload.mp3_audio.blob.key)
    end

    it "still clears the cache" do
      expect { perform }.to raise_error(LoudnessGain::Error)
      expect(Rails.cache).to have_received(:clear)
    end

    it "names the failing track" do
      expect { perform }.to raise_error(LoudnessGain::Error)
      expect(admin_job.reload.message).to eq("Track 2 (#{second.title}): boom")
    end
  end

  context "with a limiter fix in production without a backup directory" do
    before do
      allow(LoudnessCheck).to receive(:call).and_return(check_with(LoudnessCheck::Fix.new(gain_db: 3.0, method: :limiter)))
      allow(ENV).to receive(:fetch).with("LOUDNESS_BACKUP_DIR", nil).and_return(nil)
      allow(Rails.env).to receive(:production?).and_return(true)
    end

    it "refuses before touching any audio" do
      expect { perform }.to raise_error(described_class::Error, /LOUDNESS_BACKUP_DIR/)
      expect(first.reload.loudness_gain_db).to be_nil
    end
  end
end
