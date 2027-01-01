class Admin::DriveFolder
  API_URL = "https://www.googleapis.com/drive/v3/files".freeze
  FOLDER_URL = "https://drive.google.com/drive/folders".freeze
  FOLDER = "application/vnd.google-apps.folder".freeze
  FIELDS = "id,name,mimeType,size,md5Checksum,resourceKey".freeze

  LINK = %r{\A(?:https?://)?(?:drive|docs)\.google\.com/}
  ID = %r{/(?:folders|file/d)/([\w-]+)|[?&]id=([\w-]+)}
  PART_OF_SHOW = /\A(?:(?:disc|disk|cd|set|d|s)[\s._-]*\d+|encore)\z/i
  RESOURCE_KEY = /[?&]resourcekey=([\w-]+)/i

  KEPT_EXTENSIONS = (
    StagedSource::FORMATS + Admin::UploadIntake::ARCHIVE_EXTENSIONS + Admin::UploadIntake::FINGERPRINT_EXTENSIONS
  ).freeze
  LOSSLESS_EXTENSIONS = (StagedSource::FORMATS - %w[mp3]).freeze
  LIMIT_REASONS = %w[
    downloadQuotaExceeded rateLimitExceeded userRateLimitExceeded sharingRateLimitExceeded dailyLimitExceeded
  ].freeze
  PRIVATE_REASONS = %w[notFound insufficientFilePermissions].freeze

  LIMIT_MESSAGE = "Google Drive's download limit for these files has been reached. Try again later, or upload the zips.".freeze

  MAX_DEPTH = 5
  MAX_NOTES_BYTES = 1.megabyte
  MAX_NOTES_FILES = 5
  ATTEMPTS = 3

  class Error < StandardError; end

  Entry = Data.define(:path, :file)

  def self.link?(text)
    text.to_s.strip.match?(LINK)
  end

  def initialize(url)
    @id = url.to_s.match(ID)&.captures&.compact&.first
    raise Error, "That doesn't look like a Google Drive folder link" if @id.nil?
    @resource_keys = { @id => url[RESOURCE_KEY, 1] }.compact
    @folder_ids = {}
  end

  def headline
    root["name"]
  end

  def source_url
    nil
  end

  def description
    ""
  end

  def choices
    folders = folders_with_audio
    return [] if folders.size < 2 || folders.keys.all? { File.basename(it).match?(PART_OF_SHOW) }
    folders.map { |path, inside| choice(path, inside) }
  end

  def date
    notes = entries.map(&:file).select { extension(it["name"]) == "txt" && it["size"].to_i <= MAX_NOTES_BYTES }
    Admin::UploadDateSniffer.detect_in(
      texts: notes.first(MAX_NOTES_FILES).map { read(it) },
      names: [ headline, *entries.map(&:path) ]
    )
  end

  def download_to(dir)
    raise Error, "There is no audio in this Drive folder" if entries.none? { playable?(it.file["name"]) }
    entries.each_with_index.map do |entry, index|
      yield(entry.path, index, entries.size) if block_given?
      dest = File.join(dir, entry.path)
      FileUtils.mkdir_p(File.dirname(dest))
      fetch(entry.file, dest)
      dest
    end
  end

  private

  def folders_with_audio(prefix = "")
    audio = entries.select { it.path.start_with?(prefix) && playable?(it.file["name"]) }
    loose, nested = audio.partition { it.path.delete_prefix(prefix).exclude?("/") }
    folders = nested.group_by { prefix + it.path.delete_prefix(prefix).split("/").first }
    return folders if folders.size != 1 || loose.any?
    folders_with_audio("#{folders.keys.first}/")
  end

  def choice(path, inside)
    id = @folder_ids.fetch(path)
    key = @resource_keys[id]
    dated = Admin::UploadDateSniffer.detect_in(texts: [], names: [ path, *inside.map(&:path) ])
    {
      name: File.basename(path), files: inside.size, bytes: inside.sum { it.file["size"].to_i },
      url: "#{FOLDER_URL}/#{id}#{"?resourcekey=#{key}" if key}",
      date: dated ? nil : Admin::UploadDateSniffer.detect_in(texts: [], names: [ headline ])
    }
  end

  def root
    @root ||= get("#{API_URL}/#{@id}", fields: FIELDS)
  end

  def entries
    @entries ||= begin
      found = root["mimeType"] == FOLDER ? walk(@id) : [ Entry.new(path: safe_name(root["name"]), file: root) ]
      kept = found.select { KEPT_EXTENSIONS.include?(extension(it.file["name"])) && !it.file["name"].start_with?("._") }
      if kept.any? { LOSSLESS_EXTENSIONS.include?(extension(it.file["name"])) }
        kept.reject! { extension(it.file["name"]) == "mp3" }
      end
      with_unique_paths(kept.sort_by(&:path))
    end
  end

  def walk(folder_id, prefix = nil, depth = 1)
    children(folder_id).flat_map do |file|
      path = [ prefix, safe_name(file["name"]) ].compact.join("/")
      next Entry.new(path:, file:) unless file["mimeType"] == FOLDER
      @folder_ids[path] = file["id"]
      depth < MAX_DEPTH ? walk(file["id"], path, depth + 1) : []
    end
  end

  def children(folder_id)
    files = []
    token = nil
    loop do
      page = get(
        API_URL,
        q: "'#{folder_id}' in parents and trashed = false", fields: "nextPageToken,files(#{FIELDS})",
        pageSize: 1000, includeItemsFromAllDrives: true, pageToken: token
      )
      files.concat(page.fetch("files", []))
      token = page["nextPageToken"]
      break if token.blank?
    end
    files.each { @resource_keys[it["id"]] = it["resourceKey"] if it["resourceKey"] }
  end

  def with_unique_paths(entries)
    taken = entries.map { it.path.downcase }.tally
    seen = Set.new
    entries.map do |entry|
      next entry if seen.add?(entry.path.downcase)
      ext = File.extname(entry.path)
      paths = (2..).lazy.map { "#{entry.path.delete_suffix(ext)} (#{it})#{ext}" }
      path = paths.find { !taken.key?(it.downcase) && !seen.include?(it.downcase) }
      seen << path.downcase
      entry.with(path:)
    end
  end

  def safe_name(name)
    name.tr("/\\\0", "-").sub(/\A\.+/, "").presence || "_"
  end

  def extension(name)
    Admin::UploadIntake.extension(name)
  end

  def playable?(name)
    (StagedSource::FORMATS + Admin::UploadIntake::ARCHIVE_EXTENSIONS).include?(extension(name))
  end

  def get(url, params)
    response = request(url, params.compact).run
    raise_refusal(response, response.body) unless response.code == 200
    JSON.parse(response.body)
  end

  def read(file)
    response = request("#{API_URL}/#{file["id"]}", { alt: "media" }).run
    response.code == 200 ? response.body.dup.force_encoding(Encoding::UTF_8).scrub : ""
  end

  def fetch(file, dest)
    tmp = "#{dest}.part"
    problem = nil
    ATTEMPTS.times do
      problem = stream(file, tmp)
      return File.rename(tmp, dest) if problem.nil?
    end
    raise Error, "Download of #{file["name"]} failed after #{ATTEMPTS} attempts (#{problem})"
  ensure
    FileUtils.rm_f(tmp)
  end

  def stream(file, tmp)
    response = nil
    File.open(tmp, "wb") do |out|
      download = request("#{API_URL}/#{file["id"]}", { alt: "media" })
      download.on_body { |chunk| out.write(chunk) }
      response = download.run
    end
    raise_refusal(response, File.read(tmp)) if response.code.between?(400, 499)
    return response.return_message if response.code.zero?
    return "Google answered #{response.code}" unless response.code == 200
    "the file arrived damaged" unless response.success? && intact?(file, tmp)
  end

  def intact?(file, path)
    return false if file["size"] && File.size(path) != file["size"].to_i
    file["md5Checksum"].blank? || Digest::MD5.file(path).hexdigest == file["md5Checksum"]
  end

  def request(url, params)
    Typhoeus::Request.new(
      url, params: params.merge(supportsAllDrives: true), headers:, connecttimeout: 10,
      low_speed_limit: 1_000, low_speed_time: 60
    )
  end

  def headers
    keys = @resource_keys.map { |id, key| "#{id}/#{key}" }.join(",")
    { "X-Goog-Api-Key" => api_key, "X-Goog-Drive-Resource-Keys" => keys.presence }.compact
  end

  def api_key
    ENV.fetch("GOOGLE_DRIVE_API_KEY", nil).presence or raise Error, "Set GOOGLE_DRIVE_API_KEY to import from Google Drive"
  end

  def raise_refusal(response, body)
    error = JSON.parse(body).fetch("error", {})
    reasons = Array(error["errors"]).pluck("reason")
    if response.code == 404 || reasons.intersect?(PRIVATE_REASONS)
      raise Error, "This Drive folder isn't public. Ask the taper to set it to Anyone with the link, or upload the zips."
    elsif reasons.intersect?(LIMIT_REASONS)
      raise Error, LIMIT_MESSAGE
    end
    raise Error, "Google Drive refused the request: #{error["message"].to_s.gsub(api_key, "[key]")}"
  rescue JSON::ParserError
    raise Error, LIMIT_MESSAGE if response.code.in?([ 403, 429 ])
    raise Error, "Google Drive did not respond properly (#{response.code})"
  end
end
