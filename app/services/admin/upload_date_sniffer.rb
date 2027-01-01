class Admin::UploadDateSniffer
  MAX_TEXT_BYTES = 1.megabyte
  FIRST_YEAR = 1983
  ZIP_DOWNLOAD_TIME = /-\d{8}T\d{6}Z/

  class ConflictError < StandardError; end

  MONTH = /(?<month>Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)[a-z]*\.?/i
  DAY = /(?<day>\d{1,2})(?:st|nd|rd|th)?/i
  YEAR = /(?<year>(?:19|20)\d{2})(?!\d)/

  FORMATS = [
    /(?<year>(?:19[89]|20[0-4])\d)[-._ ]?(?<month>0[1-9]|1[0-2])[-._ ]?(?<day>0[1-9]|[12]\d|3[01])/,
    %r{(?<![\d/.-])(?<month>0?[1-9]|1[0-2])(?<sep>[/.-])(?<day>0?[1-9]|[12]\d|3[01])\k<sep>(?<year>(?:19|20)\d{2})(?!\d)},
    %r{(?<![\d/.-])(?<month>0?[1-9]|1[0-2])(?<sep>[/-])(?<day>0?[1-9]|[12]\d|3[01])\k<sep>(?<year>\d{2})(?![\d/-])},
    /\b#{MONTH}\s+#{DAY},?\s+#{YEAR}/i,
    /\b#{DAY}\s+(?:of\s+)?#{MONTH},?\s+#{YEAR}/i
  ].freeze

  def self.call(blobs)
    new(blobs).call
  end

  def self.detect_in(texts:, names:)
    notes = texts.reject { Admin::FingerprintList.match?(it) }
    noted = notes.lazy.filter_map { dates_in(it).first }.first
    named = dates_in(names.join("\n").gsub(ZIP_DOWNLOAD_TIME, ""))
    return noted || named.first if noted.nil? || named.empty? || named.include?(noted)
    raise ConflictError, "The notes say #{noted.strftime("%-m/%-d/%Y")} but the files are named " \
                         "#{named.first.strftime("%-m/%-d/%Y")}. Enter the show date and try again."
  end

  def self.dates_in(text)
    found = FORMATS.flat_map do |pattern|
      text.to_enum(:scan, pattern).filter_map do
        match = Regexp.last_match
        parts = [ full_year(match[:year]), month_number(match[:month]), match[:day].to_i ]
        [ match.begin(0), Date.new(*parts) ] if Date.valid_date?(*parts)
      end
    end
    found.sort_by(&:first).map(&:last)
  end

  def self.full_year(text)
    return text.to_i if text.size == 4
    text.to_i >= FIRST_YEAR % 100 ? 1900 + text.to_i : 2000 + text.to_i
  end

  def self.month_number(text)
    text.match?(/\A\d/) ? text.to_i : Date::ABBR_MONTHNAMES.index(text.capitalize)
  end
  private_class_method :dates_in, :full_year, :month_number

  def initialize(blobs)
    @blobs = blobs
  end

  def call
    self.class.detect_in(
      texts: @blobs.select { text?(it) }.filter_map { safe_download(it) },
      names: @blobs.map { Show.original_filename(it) }
    )
  end

  private

  def text?(blob)
    blob.content_type.to_s.start_with?("text/") ||
      Show.original_filename(blob).to_s.downcase.end_with?(".txt")
  end

  def safe_download(blob)
    return nil if blob.byte_size > MAX_TEXT_BYTES
    blob.download.force_encoding(Encoding::UTF_8).scrub
  rescue StandardError
    nil
  end
end
