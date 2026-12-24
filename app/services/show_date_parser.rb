class ShowDateParser < ApplicationService
  param :term

  MONTH = "(?:#{Date::ABBR_MONTHNAMES.compact.join('|')})[a-z]*\\.?".freeze
  DAY = "\\d{1,2}(?:st|nd|rd|th)?".freeze
  YEAR = "'?(?<year>\\d{4}|\\d{2})".freeze
  EXPLICIT_DATES = [
    %r{\A\d{1,4}[/.-]\d{1,2}(?:[/.-]\d{1,4})?\z},
    /\b#{MONTH}\s+#{DAY}\b/i,
    /\b#{DAY}\s+(?:of\s+)?#{MONTH}\b/i,
    /\A(?:today|yesterday)\z/i
  ].freeze
  HOLIDAYS = {
    /\Ahalloween,?\s+#{YEAR}\z/i => [ 10, 31 ],
    /\A(?:nye|new year'?s eve),?\s+#{YEAR}\z/i => [ 12, 31 ]
  }.freeze
  FIRST_SHOW_YEAR = 1983
  ISO_DATE = /\A\d{4}-\d{2}-\d{2}\z/

  def call
    return iso_date if text.match?(ISO_DATE)
    holiday_date || explicit_date
  end

  private

  def text
    @text ||= term.to_s.strip
  end

  def iso_date
    Date.iso8601(text)
  rescue Date::Error
    nil
  end

  def holiday_date
    HOLIDAYS.each do |pattern, (month, day)|
      match = pattern.match(text)
      return Date.new(full_year(match[:year]), month, day) if match
    end
    nil
  end

  def full_year(digits)
    return digits.to_i if digits.length == 4
    [ 1900, 2000 ].map { |century| century + digits.to_i }.find { |year| year >= FIRST_SHOW_YEAR }
  end

  def explicit_date
    return unless EXPLICIT_DATES.any? { |pattern| pattern.match?(text) }
    Chronic.parse(text)&.to_date
  rescue StandardError
    nil
  end
end
