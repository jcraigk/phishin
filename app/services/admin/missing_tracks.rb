class Admin::MissingTracks
  def self.call(filenames:, lists:, tags:)
    new(filenames:, lists:, tags:).call
  end

  def initialize(filenames:, lists:, tags:)
    @arrived = filenames.map { key(it) }
    @lists = lists.map { |names| names.map { File.basename(it) }.select { audio?(it) } }
    @tags = tags
  end

  def call
    relevant = @lists.select { |names| names.any? { arrived?(it) } }
    relevant.any? ? relevant.flatten.reject { arrived?(it) }.uniq : absent_from_total
  end

  private

  def arrived?(name)
    @arrived.include?(key(name))
  end

  def absent_from_total
    numbers = @tags.map { it["track"].to_i }
    totals = @tags.map { total(it) }.uniq
    return [] unless totals.size == 1 && totals.first.positive? && numbers.uniq.size == numbers.size
    ((1..totals.first).to_a - numbers).map { "Track #{it}" }
  end

  def total(tags)
    (tags["tracktotal"] || tags["totaltracks"] || tags["track"].to_s.split("/")[1]).to_i
  end

  def audio?(name)
    StagedSource::FORMATS.include?(Admin::UploadIntake.extension(name))
  end

  def key(name)
    File.basename(name, ".*").downcase
  end
end
