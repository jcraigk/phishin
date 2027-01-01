require "rails_helper"

RSpec.describe Admin::AudioProbe do
  describe ".tags" do
    let(:dir) { Dir.mktmpdir("audio_probe") }

    after { FileUtils.rm_rf(dir) }

    it "reads the tags under lowercase names" do
      path = File.join(dir, "t15.flac")
      system("ffmpeg", "-y", "-v", "error", "-f", "lavfi", "-i", "sine=frequency=440:duration=1",
             "-metadata", "TITLE=Pillow Jets, Pt. 1", "-metadata", "TRACK=15", "-metadata", "TRACKTOTAL=22", path, exception: true)
      expect(described_class.tags(path)).to include("title" => "Pillow Jets, Pt. 1", "track" => "15", "tracktotal" => "22")
    end

    it "is empty for a file it cannot read" do
      path = File.join(dir, "broken.flac")
      File.write(path, "not audio")
      expect(described_class.tags(path)).to eq({})
    end
  end
end
