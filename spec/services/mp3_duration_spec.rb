require "rails_helper"

RSpec.describe Mp3Duration do
  let(:dir) { Rails.root.join("tmp/spec/mp3_duration") }
  let(:whole) { dir.join("whole.mp3") }
  let(:truncated) { dir.join("truncated.mp3") }

  before do
    FileUtils.mkdir_p(dir)
    system(
      "ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", "sine=frequency=440:duration=30",
      "-ac", "2", "-c:a", "libmp3lame", "-q:a", "2", whole.to_s, exception: true
    )
    File.binwrite(truncated, File.binread(whole).byteslice(0, File.size(whole) / 3))
  end

  after { FileUtils.rm_rf(dir) }

  it "returns the header duration of a well-formed file" do
    expect(described_class.call(whole)).to be_within(0.01).of(30.0)
  end

  it "counts the audio when the header claims more than the file holds" do
    expect(described_class.call(truncated)).to be_within(0.1).of(9.93)
  end
end
