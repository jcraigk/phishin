require "rails_helper"

RSpec.describe Admin::DriveFolder do
  let(:url) { "https://drive.google.com/drive/folders/ROOT_id-1?usp=sharing" }
  let(:dir) { Dir.mktmpdir("drive_folder") }
  let(:requests) { [] }
  let(:tree) { { "ROOT_id-1" => [ audio("t02.flac"), audio("t01.flac") ] } }
  let(:root) { folder("ROOT_id-1", "Phish2026.12.30.mk22") }
  let(:contents) { Hash.new { |_, id| "bytes of #{id}" } }

  before do
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with("GOOGLE_DRIVE_API_KEY", nil).and_return("secret-key")
    Typhoeus.stub(/googleapis/) { |request| respond(request) }
  end

  after do
    Typhoeus::Expectation.clear
    FileUtils.rm_rf(dir)
  end

  def folder(id, name) = { id:, name:, mimeType: "application/vnd.google-apps.folder" }

  def audio(name, id: name, **attrs)
    content = contents[id]
    { id:, name:, mimeType: "audio/flac", size: content.bytesize.to_s, md5Checksum: Digest::MD5.hexdigest(content), **attrs }
  end

  def json(body, code: 200) = Typhoeus::Response.new(code:, body: body.to_json)

  def failure(code, reason, message = "nope")
    json({ error: { code:, message:, errors: [ { reason: } ] } }, code:)
  end

  def respond(request)
    requests << request
    params = request.options[:params].to_h.with_indifferent_access
    id = request.base_url[%r{/files/([^/?]+)}, 1]
    if params[:alt] == "media"
      Typhoeus::Response.new(code: 200, body: contents[id])
    elsif id
      json(root)
    else
      page(params)
    end
  end

  def page(params)
    children = tree.fetch(params[:q][/'([^']+)' in parents/, 1])
    json({ files: children })
  end

  def names_in(path) = Dir.glob("**/*", base: path).select { File.file?(File.join(path, it)) }.sort

  describe ".link?" do
    [
      "https://drive.google.com/drive/folders/abc?usp=sharing", "https://drive.google.com/drive/u/0/folders/abc",
      "https://drive.google.com/file/d/abc/view", "https://drive.google.com/open?id=abc", " drive.google.com/drive/folders/abc "
    ].each do |link|
      it("accepts #{link}") { expect(described_class.link?(link)).to be(true) }
    end

    [ "https://archive.org/details/ph2026-12-30", "ph2026-12-30.ck61", "https://evil.com/drive.google.com/folders/abc", "" ].each do |link|
      it("rejects #{link.inspect}") { expect(described_class.link?(link)).to be(false) }
    end
  end

  it "rejects a Drive address with no file or folder in it" do
    expect { described_class.new("https://drive.google.com/drive/my-drive") }.to raise_error(described_class::Error, /folder link/)
  end

  it "takes its headline from the folder name and offers no public source url" do
    item = described_class.new(url)
    expect(item.headline).to eq("Phish2026.12.30.mk22")
    expect(item.source_url).to be_nil
  end

  describe "#download_to" do
    it "writes each file and reports progress in name order" do
      seen = []
      described_class.new(url).download_to(dir) { |name, index, total| seen << [ name, index, total ] }
      expect(names_in(dir)).to eq(%w[t01.flac t02.flac])
      expect(File.read(File.join(dir, "t01.flac"))).to eq("bytes of t01.flac")
      expect(seen).to eq([ [ "t01.flac", 0, 2 ], [ "t02.flac", 1, 2 ] ])
    end

    it "includes subfolders" do
      tree["ROOT_id-1"] = [ folder("D1", "Disc 1"), folder("D2", "Disc 2") ]
      tree["D1"] = [ audio("t01.flac", id: "a") ]
      tree["D2"] = [ audio("t01.flac", id: "b") ]
      described_class.new(url).download_to(dir)
      expect(names_in(dir)).to eq([ "Disc 1/t01.flac", "Disc 2/t01.flac" ])
    end

    it "follows result pages" do
      allow(self).to receive(:page) do |params|
        params[:pageToken] == "next" ? json({ files: [ audio("t02.flac") ] }) : json({ files: [ audio("t01.flac") ], nextPageToken: "next" })
      end
      described_class.new(url).download_to(dir)
      expect(names_in(dir)).to eq(%w[t01.flac t02.flac])
    end

    it "downloads a link to a single zip" do
      root.replace(audio("show.zip", id: "ZIP"))
      described_class.new("https://drive.google.com/file/d/ZIP/view").download_to(dir)
      expect(names_in(dir)).to eq(%w[show.zip])
    end

    it "keeps audio, archives, notes and fingerprints and skips the rest" do
      tree["ROOT_id-1"] = [ "a.flac", "b.zip", "notes.txt", "c.ffp", "folder.jpg", "x.cue", "._a.flac" ].map { audio(it) }
      described_class.new(url).download_to(dir)
      expect(names_in(dir)).to eq(%w[a.flac b.zip c.ffp notes.txt])
    end

    it "skips mp3s when the folder also has lossless audio" do
      tree["ROOT_id-1"] = [ audio("t01.flac"), audio("t01.mp3") ]
      described_class.new(url).download_to(dir)
      expect(names_in(dir)).to eq(%w[t01.flac])
    end

    it "keeps both of two files that share a name" do
      tree["ROOT_id-1"] = [ audio("t01.flac", id: "a"), audio("t01.flac", id: "b") ]
      described_class.new(url).download_to(dir)
      expect(names_in(dir)).to eq([ "t01 (2).flac", "t01.flac" ])
    end

    it "never renames a duplicate over a real file" do
      tree["ROOT_id-1"] = [ audio("t01.flac", id: "a"), audio("t01.flac", id: "b"), audio("t01 (2).flac", id: "c") ]
      described_class.new(url).download_to(dir)
      expect(Dir.children(dir).map { File.read(File.join(dir, it)) }).to contain_exactly("bytes of a", "bytes of b", "bytes of c")
    end

    it "keeps hostile names inside the directory" do
      tree["ROOT_id-1"] = [ audio("../x.flac", id: "x"), folder("UP", "..") ]
      tree["UP"] = [ audio("y.flac") ]
      described_class.new(url).download_to(File.join(dir, "incoming"))
      expect(names_in(dir)).to all(start_with("incoming/"))
      expect(names_in(dir).size).to eq(2)
    end

    it "retries a damaged download, then gives up naming the file and leaving nothing behind" do
      tree["ROOT_id-1"] = [ audio("t01.flac", md5Checksum: "0" * 32) ]
      expect { described_class.new(url).download_to(dir) }.to raise_error(described_class::Error, /t01\.flac failed after 3 attempts/)
      expect(requests.count { it.options[:params].to_h[:alt] == "media" }).to eq(3)
      expect(names_in(dir)).to be_empty
    end

    it "sends the key and any resource key in headers, never in the url" do
      described_class.new("#{url}&resourcekey=0-abc").download_to(dir)
      expect(requests.map { it.options[:headers]["X-Goog-Api-Key"] }.uniq).to eq([ "secret-key" ])
      expect(requests.map { it.options[:headers]["X-Goog-Drive-Resource-Keys"] }).to all(include("ROOT_id-1/0-abc"))
      expect(requests.map(&:url)).to all(satisfy { !it.include?("secret-key") })
    end
  end

  describe "#choices" do
    def versions(*names, files: %w[t01.flac t02.flac])
      names.each_with_index do |name, i|
        tree["V#{i}"] = files.map { |file| audio(file, id: "#{i}-#{file}") }
      end
      names.each_with_index.map { |name, i| folder("V#{i}", name) }
    end

    it "offers each version of a show with its link and size" do
      tree["ROOT_id-1"] = versions("2026.12.30.mk21", "2026.12.30.mk22")
      expect(described_class.new(url).choices).to eq([
        { name: "2026.12.30.mk21", files: 2, bytes: 38, url: "https://drive.google.com/drive/folders/V0", date: nil },
        { name: "2026.12.30.mk22", files: 2, bytes: 38, url: "https://drive.google.com/drive/folders/V1", date: nil }
      ])
    end

    it "looks past a folder that only wraps the versions" do
      tree["ROOT_id-1"] = [ folder("WRAP", "Phish") ]
      tree["WRAP"] = versions("mk21", "mk22")
      expect(described_class.new(url).choices.pluck(:name)).to eq(%w[mk21 mk22])
    end

    it "passes along the outer folder's date when the versions carry none" do
      tree["ROOT_id-1"] = versions("mk21", "mk22")
      expect(described_class.new(url).choices.pluck(:date)).to eq([ Date.new(2026, 12, 30) ] * 2)
    end

    it "keeps the resource key a folder needs" do
      tree["ROOT_id-1"] = versions("mk21", "mk22")
      tree["ROOT_id-1"][0][:resourceKey] = "0-xyz"
      expect(described_class.new(url).choices.first[:url]).to eq("https://drive.google.com/drive/folders/V0?resourcekey=0-xyz")
    end

    it "offers nothing for a plain show folder" do
      expect(described_class.new(url).choices).to eq([])
    end

    it "offers nothing for one show split into discs or sets" do
      tree["ROOT_id-1"] = versions("Disc 1", "disc 2")
      expect(described_class.new(url).choices).to eq([])
      tree["ROOT_id-1"] = versions("Set 1", "Set 2", "Encore")
      expect(described_class.new(url).choices).to eq([])
    end

    it "ignores folders without audio and mp3 copies of lossless files" do
      tree["ROOT_id-1"] = [ folder("F", "flac"), folder("M", "mp3"), folder("P", "pictures") ]
      tree["F"] = [ audio("t01.flac") ]
      tree["M"] = [ audio("t01.mp3") ]
      tree["P"] = [ audio("notes.txt") ]
      expect(described_class.new(url).choices).to eq([])
    end
  end

  describe "#date" do
    it "reads the notes when no name carries a date" do
      root[:name] = "New show"
      tree["ROOT_id-1"] << audio("notes.txt")
      contents["notes.txt"] = "Phish\nDecember 29, 2026"
      expect(described_class.new(url).date).to eq(Date.new(2026, 12, 29))
    end

    it "falls back to the folder name" do
      expect(described_class.new(url).date).to eq(Date.new(2026, 12, 30))
    end

    it "is nil when nothing carries one" do
      root[:name] = "New show"
      expect(described_class.new(url).date).to be_nil
    end
  end

  describe "errors" do
    def message_for(response)
      allow(self).to receive(:respond).and_return(response)
      described_class.new(url).download_to(dir)
    rescue described_class::Error => e
      e.message
    end

    it "explains a folder that is not public" do
      expect(message_for(failure(404, "notFound"))).to eq(
        "This Drive folder isn't public. Ask the taper to set it to Anyone with the link, or upload the zips."
      )
    end

    {
      "could not resolve host" => { code: 0, return_code: :couldnt_resolve_host },
      "Google answered 503" => { code: 503 },
      "the file arrived damaged" => { code: 200, body: "wrong" }
    }.each do |reason, response|
      it "says a download kept failing because #{reason}" do
        allow(self).to receive(:respond).and_wrap_original do |original, request|
          request.options[:params].to_h[:alt] == "media" ? Typhoeus::Response.new(**response) : original.call(request)
        end
        expect { described_class.new(url).download_to(dir) }
          .to raise_error(described_class::Error, /\ADownload of t01\.flac failed after 3 attempts \(#{reason}.*\)\z/i)
      end
    end

    it "explains a download limit" do
      expect(message_for(failure(403, "downloadQuotaExceeded"))).to include("download limit")
    end

    it "suggests waiting or uploading when Google blocks the server with a web page" do
      expect(message_for(Typhoeus::Response.new(code: 403, body: "<html>sorry</html>"))).to include("Try again later, or upload the zips")
    end

    it "passes on any other refusal without the key" do
      message = message_for(failure(400, "badRequest", "API key secret-key not valid"))
      expect(message).to include("not valid")
      expect(message).not_to include("secret-key")
    end

    it "reports a folder with no audio" do
      tree["ROOT_id-1"] = [ audio("notes.txt") ]
      expect { described_class.new(url).download_to(dir) }.to raise_error(described_class::Error, /no audio/)
    end

    it "reports a missing key" do
      allow(ENV).to receive(:fetch).with("GOOGLE_DRIVE_API_KEY", nil).and_return("")
      expect { described_class.new(url).date }.to raise_error(described_class::Error, /GOOGLE_DRIVE_API_KEY/)
    end
  end
end
