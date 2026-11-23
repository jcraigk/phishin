require "rails_helper"

RSpec.describe LoudnessMeter do
  subject(:result) { described_class.call(path) }

  let(:dir) { Rails.root.join("tmp/spec/loudness") }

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

  context "with a steady tone" do
    let(:path) { render("tone_minus20", "sine=frequency=440:duration=10,volume=-20dB") }
    let(:louder) { described_class.call(render("tone_minus10", "sine=frequency=440:duration=10,volume=-10dB")) }

    it "measures integrated loudness on a decibel scale" do
      expect(louder.integrated_lufs - result.integrated_lufs).to be_within(0.5).of(10.0)
    end

    it "measures true peak on a decibel scale" do
      expect(louder.true_peak_db - result.true_peak_db).to be_within(0.5).of(10.0)
    end

    it "reports a narrow loudness range" do
      expect(result.range_lu).to be < 1.0
    end

    it "reports short-term max near the integrated level" do
      expect(result.max_short_term_lufs).to be_within(1.0).of(result.integrated_lufs)
    end
  end

  context "with a quiet passage followed by a loud burst" do
    let(:path) do
      render(
        "quiet_then_burst",
        "sine=frequency=440:duration=43,volume='if(lt(t,40),0.1,1)':eval=frame"
      )
    end

    it "reports a short-term max well above the integrated level" do
      expect(result.max_short_term_lufs - result.integrated_lufs).to be > 10.0
    end
  end

  context "with digital silence" do
    let(:path) { render("silence", "anullsrc=r=44100:cl=stereo:d=5") }

    it "reports no integrated loudness" do
      expect(result.integrated_lufs).to be_nil
    end

    it "reports no short-term max" do
      expect(result.max_short_term_lufs).to be_nil
    end
  end

  context "with a file ffmpeg cannot read" do
    let(:path) do
      FileUtils.mkdir_p(dir)
      dir.join("garbage.mp3").tap { File.write(it, "not audio") }
    end

    it "raises with the path in the message" do
      expect { result }.to raise_error(described_class::Error, /garbage\.mp3/)
    end
  end
end
