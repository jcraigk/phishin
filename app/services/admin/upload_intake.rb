class Admin::UploadIntake
  AUDIO_EXTENSIONS = StagedSource::FORMATS
  ARCHIVE_EXTENSIONS = %w[zip rar 7z tar tgz].freeze
  FINGERPRINT_EXTENSIONS = %w[txt ffp md5 st5].freeze

  class Error < StandardError; end

  def self.extension(path)
    File.extname(path.to_s).delete(".").downcase
  end

  def initialize(dir)
    @dir = Pathname(dir)
  end

  def receive(signed_ids)
    Array(signed_ids).each do |signed_id|
      blob = ActiveStorage::Blob.find_signed!(signed_id)
      dest = @dir.join(File.basename(Show.original_filename(blob)))
      File.open(dest, "wb") { |file| blob.download { |chunk| file.write(chunk) } }
      blob.purge
      next unless ARCHIVE_EXTENSIONS.include?(self.class.extension(dest))
      yield File.basename(dest) if block_given?
      unpack(dest)
    end
    self
  end

  def unpack_all
    files.select { ARCHIVE_EXTENSIONS.include?(self.class.extension(it)) }.each do |archive|
      yield File.basename(archive) if block_given?
      unpack(archive)
    end
  end

  def audio_files
    files.select { AUDIO_EXTENSIONS.include?(self.class.extension(it)) }.sort_by { natural_key(it) }
  end

  def notes_text
    texts("txt").reject { Admin::FingerprintList.match?(it) }.join("\n\n").strip
  end

  def fingerprint_lists
    texts(*FINGERPRINT_EXTENSIONS).map { Admin::FingerprintList.filenames(it) }.reject(&:empty?)
  end

  private

  def texts(*extensions)
    files.select { extensions.include?(self.class.extension(it)) }.sort
         .map { File.read(it, encoding: "UTF-8", invalid: :replace).scrub }
  end

  def natural_key(path)
    Pathname(path).relative_path_from(@dir).each_filename.map do |part|
      part.downcase.scan(/\d+|\D+/).map { it.match?(/\A\d/) ? [ 0, it.to_i, it ] : [ 1, 0, it ] }
    end
  end

  def files
    Dir.glob(@dir.join("**/*")).select do |path|
      File.file?(path) && !File.symlink?(path) &&
        !path.include?("__MACOSX") && !File.basename(path).start_with?(".")
    end
  end

  def unpack(archive)
    basename = File.basename(archive)
    refuse_to_overwrite(archive)
    system("bsdtar", "-xf", archive.to_s, "-C", @dir.to_s) or raise Error, "could not unpack #{basename}"
    FileUtils.rm_f(archive)
    raise Error, "#{basename} unpacked nothing" if files.empty?
  end

  def refuse_to_overwrite(archive)
    listing, _status = Open3.capture2("bsdtar", "-tf", archive.to_s)
    clash = listing.scrub.lines(chomp: true).find do |entry|
      AUDIO_EXTENSIONS.include?(self.class.extension(entry)) && @dir.join(entry).file?
    end
    return if clash.nil?
    raise Error, "#{File.basename(archive)} has another #{File.basename(clash)}. " \
                 "Rename the files so each is different, or upload one folder per set."
  end
end
