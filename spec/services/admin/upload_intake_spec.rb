require "rails_helper"

RSpec.describe Admin::UploadIntake do
  let(:dir) { Dir.mktmpdir("upload_intake") }
  let(:intake) { described_class.new(dir) }

  after { FileUtils.rm_rf(dir) }

  def upload(name, content)
    ActiveStorage::Blob.create_and_upload!(io: StringIO.new(content), filename: name, content_type: "application/octet-stream").signed_id
  end

  it "receives uploads and lists audio files and notes" do
    intake.receive([ upload("b.FLAC", "x"), upload("a.mp3", "x"), upload("info.txt", "Taper: someone") ])
    expect(intake.audio_files.map { File.basename(it) }).to eq([ "a.mp3", "b.FLAC" ])
    expect(intake.notes_text).to eq("Taper: someone")
  end

  it "unpacks archives and reports their name" do
    Dir.mktmpdir do |src|
      File.write(File.join(src, "d1t01.flac"), "x")
      File.write(File.join(src, "notes.txt"), "hello")
      zip = File.join(src, "show.zip")
      system("bsdtar", "-a", "-cf", zip, "-C", src, "d1t01.flac", "notes.txt", exception: true)
      names = []
      intake.receive([ upload("show.zip", File.binread(zip)) ]) { |name| names << name }
      expect(names).to eq([ "show.zip" ])
    end
    expect(intake.audio_files.map { File.basename(it) }).to eq([ "d1t01.flac" ])
    expect(intake.notes_text).to eq("hello")
  end

  it "keeps fingerprint files out of the notes and lists the files they name" do
    intake.receive([
      upload("info.txt", "Taper: someone"),
      upload("show.ffp.txt", "t01.flac:#{'a' * 32}\nt02.flac:#{'b' * 32}")
    ])
    expect(intake.notes_text).to eq("Taper: someone")
    expect(intake.fingerprint_lists).to eq([ %w[t01.flac t02.flac] ])
  end

  it "reads fingerprints from .ffp and .md5 files" do
    File.write(File.join(dir, "show.ffp"), "t01.flac:#{'a' * 32}")
    File.write(File.join(dir, "show.md5"), "#{'b' * 32} *t02.flac")
    expect(intake.fingerprint_lists).to eq([ %w[t01.flac], %w[t02.flac] ])
  end

  it "orders files by number, folder by folder" do
    [ "Disc 2/1.flac", "Disc 1/10.flac", "Disc 1/2.flac", "Disc 1/1.flac", "Disc 10/1.flac" ].each do |name|
      path = File.join(dir, name)
      FileUtils.mkdir_p(File.dirname(path))
      File.write(path, "x")
    end
    expect(intake.audio_files.map { Pathname(it).relative_path_from(dir).to_s })
      .to eq([ "Disc 1/1.flac", "Disc 1/2.flac", "Disc 1/10.flac", "Disc 2/1.flac", "Disc 10/1.flac" ])
  end

  it "ignores symlinked files so an archive cannot read server files into notes" do
    Dir.mktmpdir do |src|
      File.write(File.join(src, "d1t01.flac"), "x")
      File.symlink("/etc/hosts", File.join(src, "notes.txt"))
      File.symlink("/etc/hosts", File.join(src, "d1t02.flac"))
      zip = File.join(src, "show.zip")
      system("bsdtar", "-a", "-cf", zip, "-C", src, "d1t01.flac", "notes.txt", "d1t02.flac", exception: true)
      intake.receive([ upload("show.zip", File.binread(zip)) ])
    end
    expect(intake.audio_files.map { File.basename(it) }).to eq([ "d1t01.flac" ])
    expect(intake.notes_text).to eq("")
  end

  it "stops rather than let one zip replace another's track" do
    Dir.mktmpdir do |src|
      File.write(File.join(src, "t01.flac"), "x")
      File.write(File.join(src, "info.txt"), "notes")
      [ "Set 1.zip", "Set 2.zip" ].each do |name|
        system("bsdtar", "-a", "-cf", File.join(dir, name), "-C", src, "t01.flac", "info.txt", exception: true)
      end
    end
    expect { intake.unpack_all }.to raise_error(described_class::Error, "Set 2.zip has another t01.flac. Rename the files so each is different, or upload one folder per set.")
  end

  it "unpacks split zips of one folder together, even when both carry the notes" do
    Dir.mktmpdir do |src|
      %w[t01.flac t02.flac info.txt].each { File.write(File.join(src, it), it) }
      system("bsdtar", "-a", "-cf", File.join(dir, "show-001.zip"), "-C", src, "t01.flac", "info.txt", exception: true)
      system("bsdtar", "-a", "-cf", File.join(dir, "show-002.zip"), "-C", src, "t02.flac", "info.txt", exception: true)
    end
    intake.unpack_all
    expect(intake.audio_files.map { File.basename(it) }).to eq(%w[t01.flac t02.flac])
  end

  it "raises when an archive unpacks nothing" do
    Dir.mktmpdir do |src|
      zip = File.join(src, "empty.zip")
      Dir.mktmpdir { |scratch| system("bsdtar", "-a", "-cf", zip, "-C", scratch, ".", exception: true) }
      expect { intake.receive([ upload("empty.zip", File.binread(zip)) ]) }
        .to raise_error(described_class::Error, /unpacked nothing/)
    end
  end
end
