require "rails_helper"

RSpec.describe Admin::ArchiveItem do
  let(:identifier) { "ph2024-07-19.flac16" }
  let(:metadata) do
    {
      metadata: { description: "<p>Source: Schoeps MK4 &gt; SD</p><br><br /><br />Taper: X<br />Set I:<br />01. Ghost &gt;" },
      files: [
        { name: "ph2024-07-19d1t02.flac", format: "Flac" },
        { name: "ph2024-07-19d1t01.flac", format: "Flac" },
        { name: "ph2024-07-19d1t01.mp3", format: "VBR MP3" },
        { name: "ph2024-07-19d1t01.png", format: "PNG" },
        { name: "ph2024-07-19.ffp", format: "Flac FingerPrint" }
      ]
    }
  end

  before { allow(Typhoeus).to receive(:get) { instance_double(Typhoeus::Response, code: 200, body: metadata.to_json) } }

  it "raises on an identifier that could escape into a path or url" do
    expect { described_class.new("../../evil") }.to raise_error(ArgumentError, /invalid archive.org identifier/)
  end

  it "accepts a valid identifier" do
    expect { described_class.new(identifier) }.not_to raise_error
  end

  it "picks the lossless files in name order and ignores everything else" do
    item = described_class.new(identifier)
    expect(item.files.map { it["name"] })
      .to eq([ "ph2024-07-19d1t01.flac", "ph2024-07-19d1t02.flac" ])
  end

  it "skips lossless files archive.org derived from another lossless file in the item" do
    metadata[:files] = [
      { name: "01 Fuego.wav", format: "WAVE", source: "original" },
      { name: "02 Ghost.wav", format: "WAVE", source: "original" },
      { name: "02 Ghost.flac", format: "Flac", source: "derivative", original: "02 Ghost.wav" },
      { name: "02 Ghost.mp3", format: "VBR MP3", source: "derivative", original: "02 Ghost.wav" }
    ]
    expect(described_class.new(identifier).files.map { it["name"] })
      .to eq([ "01 Fuego.wav", "02 Ghost.wav" ])
  end

  it "falls back to mp3 when the item has no lossless audio" do
    metadata[:files].reject! { it[:format] == "Flac" }
    expect(described_class.new(identifier).files.map { it["name"] })
      .to eq([ "ph2024-07-19d1t01.mp3" ])
  end

  it "raises when the item has no audio at all" do
    metadata[:files] = [ { name: "x.png", format: "PNG" } ]
    expect { described_class.new(identifier).files }.to raise_error(described_class::NoAudioError)
  end

  it "raises when the item does not exist" do
    allow(Typhoeus).to receive(:get).and_return(instance_double(Typhoeus::Response, code: 200, body: "{}"))
    expect { described_class.new("nope").files }.to raise_error(described_class::NotFoundError)
  end

  it "turns the description into plain text, keeping paragraph breaks and decoding entities" do
    expect(described_class.new(identifier).description)
      .to eq("Source: Schoeps MK4 > SD\n\nTaper: X\nSet I:\n01. Ghost >")
  end

  it "breaks lines at div boundaries" do
    metadata[:metadata][:description] = "<div>SET I </div><div>01) Tuning</div><div>02) David Bowie</div><div><br /></div><div>SET II</div>"
    expect(described_class.new(identifier).description).to eq("SET I\n01) Tuning\n02) David Bowie\n\nSET II")
  end

  it "links to the details page" do
    expect(described_class.new(identifier).details_url).to eq("https://archive.org/details/ph2024-07-19.flac16")
  end

  describe "#download_to" do
    let(:dir) { Rails.root.join("tmp/spec/archive_item") }

    before { FileUtils.rm_rf(dir) }

    it "fetches each chosen file with curl into the directory" do
      item = described_class.new(identifier)
      allow(item).to receive(:system) do |*args|
        File.write(args[-2], "flac bytes")
        true
      end
      paths = item.download_to(dir)
      expect(paths.map { File.basename(it) }).to eq([ "ph2024-07-19d1t01.flac", "ph2024-07-19d1t02.flac" ])
      expect(File.read(paths.first)).to eq("flac bytes")
      expect(item).to have_received(:system).with(
        "curl", "-sfL", "--globoff", "--retry", "2", "-o", anything,
        "https://archive.org/download/ph2024-07-19.flac16/ph2024-07-19d1t01.flac"
      )
    end

    it "raises after three failed attempts" do
      item = described_class.new(identifier)
      allow(item).to receive(:system).and_return(false)
      expect { item.download_to(dir) }.to raise_error(described_class::DownloadError)
    end

    it "leaves no partial file behind after a failed download" do
      item = described_class.new(identifier)
      allow(item).to receive(:system).and_return(false)
      expect { item.download_to(dir) }.to raise_error(described_class::DownloadError)
      expect(Dir.glob(dir.join("*.part"))).to be_empty
    end

    describe "mirrors" do
      let(:item) { described_class.new(identifier) }
      let(:first) { "https://ia601605.us.archive.org/27/items/#{identifier}/ph2024-07-19d1t01.flac" }
      let(:urls) { [] }

      before do
        metadata.merge!(d1: "ia601605.us.archive.org", d2: "ia801605.us.archive.org", dir: "/27/items/#{identifier}")
      end

      def serve(failing: [], content: "flac bytes")
        allow(item).to receive(:system) do |*args|
          urls << args.last
          next false if failing.any? { args.last.include?(it) }
          File.write(args[-2], content)
          true
        end
      end

      it "gives up on a mirror that is too slow" do
        serve
        item.download_to(dir)
        expect(item).to have_received(:system).with(
          "curl", "-sfL", "--globoff", "--connect-timeout", "10", "--speed-limit", "1000000", "--speed-time", "15",
          "-o", anything, first
        )
      end

      it "moves to the other mirror and stays there for the remaining files" do
        serve(failing: [ "ia601605" ])
        item.download_to(dir)
        expect(urls.map { URI(it).host })
          .to eq(%w[ia601605.us.archive.org ia801605.us.archive.org ia801605.us.archive.org])
      end

      it "falls back to the standard download url when every mirror fails" do
        serve(failing: %w[ia601605 ia801605])
        item.download_to(dir)
        expect(urls.last(2).map { URI(it).host }).to eq(%w[archive.org archive.org])
      end

      it "rejects a download whose checksum does not match" do
        metadata[:files].first(2).each { it[:md5] = Digest::MD5.hexdigest("flac bytes") }
        serve(content: "truncated")
        expect { item.download_to(dir) }.to raise_error(described_class::DownloadError)
      end

      it "accepts a download whose checksum matches" do
        metadata[:files].first(2).each { it[:md5] = Digest::MD5.hexdigest("flac bytes") }
        serve
        expect(item.download_to(dir).size).to eq(2)
      end
    end

    it "downloads a hostile file name into the directory by its basename only" do
      metadata[:files] = [ { name: "../../escape.flac", format: "Flac" } ]
      item = described_class.new(identifier)
      allow(item).to receive(:system) do |*args|
        File.write(args[-2], "flac bytes")
        true
      end
      paths = item.download_to(dir)
      expect(paths).to eq([ dir.join("escape.flac").to_s ])
      expect(item).to have_received(:system).with(
        "curl", "-sfL", "--globoff", "--retry", "2", "-o", anything,
        "https://archive.org/download/#{identifier}/../../escape.flac"
      )
    end
  end
end
