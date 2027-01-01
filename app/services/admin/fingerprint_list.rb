module Admin::FingerprintList
  MAX_HEADER_LINES = 3

  CHECKSUM = /(?<![0-9a-f])[0-9a-f]{32}(?![0-9a-f])/i
  NAME_FIRST = /\A(?<name>.+?):#{CHECKSUM}\z/
  CHECKSUM_FIRST = /\A#{CHECKSUM}\s+(?:\[shntool\]\s+)?\*?(?<name>.+)\z/

  def self.match?(text)
    listed, other = lines(text).partition { it.match?(CHECKSUM) }
    listed.size > other.size && other.size <= MAX_HEADER_LINES
  end

  def self.filenames(text)
    lines(text).filter_map { (it.match(NAME_FIRST) || it.match(CHECKSUM_FIRST))&.[](:name)&.strip }
  end

  def self.lines(text)
    text.to_s.each_line.map(&:strip).reject { it.empty? || it.start_with?(";") }
  end
  private_class_method :lines
end
