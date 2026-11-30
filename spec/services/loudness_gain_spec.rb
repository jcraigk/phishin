require "rails_helper"

RSpec.describe LoudnessGain do
  let(:dir) { Rails.root.join("tmp/spec/loudness") }
  let(:output) { dir.join("gain_output_#{SecureRandom.hex(4)}.mp3") }
  let(:quiet) { render("tone_minus20", "sine=frequency=440:duration=10,volume=-20dB") }
  let(:hot) { render("tone_minus3", "sine=frequency=440:duration=10,volume=-3dB") }

  after { FileUtils.rm_f(output) }

  def render(name, filter)
    path = dir.join("#{name}.mp3")
    return path if File.exist?(path)
    FileUtils.mkdir_p(dir)
    system(
      "ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", filter,
      "-ac", "2", "-b:a", "128k", path.to_s, exception: true
    )
    path
  end

  def apply(source, gain_db, method)
    described_class.call(source:, destination: output, gain_db:, method:)
    LoudnessMeter.call(output)
  end


  describe "lossless" do
    it "moves the level by the requested gain" do
      expect(apply(quiet, 3.0, :lossless).integrated_lufs - LoudnessMeter.call(quiet).integrated_lufs)
        .to be_within(0.2).of(3.0)
    end

    it "cuts as well as boosts" do
      expect(apply(quiet, -4.5, :lossless).integrated_lufs - LoudnessMeter.call(quiet).integrated_lufs)
        .to be_within(0.2).of(-4.5)
    end

    it "rejects gain that is not a whole number of steps" do
      expect { described_class.call(source: quiet, destination: output, gain_db: 2.0, method: :lossless) }
        .to raise_error(LoudnessGain::Error, /multiple of 1.5/)
    end

    it "leaves the source untouched" do
      digest = Digest::SHA256.file(quiet).hexdigest
      apply(quiet, 3.0, :lossless)
      expect(Digest::SHA256.file(quiet).hexdigest).to eq(digest)
    end
  end

  describe "limiter" do
    it "applies the full gain where the peaks allow it" do
      expect(apply(quiet, 6.0, :limiter).integrated_lufs - LoudnessMeter.call(quiet).integrated_lufs)
        .to be_within(0.5).of(6.0)
    end

    it "holds true peak under the ceiling" do
      expect(apply(hot, 8.0, :limiter).true_peak_db).to be <= -1.2
    end

    it "keeps the duration" do
      apply(hot, 8.0, :limiter)
      probe = ->(path) { `ffprobe -v error -show_entries format=duration -of csv=p=0 #{path}`.to_f }
      expect(probe.(output)).to be_within(0.1).of(probe.(hot))
    end
  end

  it "rejects an unknown method" do
    expect { described_class.call(source: quiet, destination: output, gain_db: 3.0, method: :magic) }
      .to raise_error(LoudnessGain::Error, /Unknown method/)
  end
end
