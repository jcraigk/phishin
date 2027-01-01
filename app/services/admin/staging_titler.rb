class Admin::StagingTitler
  DEFAULT_SET = "1"
  PLACEHOLDER = /\A(?:(?:track|title|untitled)\s*\d*|\d{1,2})?\z/i
  TRACK_NUMBER = /\A(?:d\d+)?\s*(?:t(?:rack)?)?\s*\d{1,3}[\s.\-_:)]+/i
  SEGUE_MARK = /[\s>\-]+\z/

  def self.call(show:, sources:, notes: nil, tags: [])
    new(show:, sources:, notes:, tags:).call
  end

  def initialize(show:, sources:, notes: nil, tags: [])
    @show = show
    @sources = sources
    @notes = notes
    @tags = tags
    @used = []
  end

  def call
    from_tags
    from_position_or_filename
    @sources.each_with_index { |source, index| rows[index] ||= named_row(source, index) }
    fill_sets
  end

  private

  def rows
    @rows ||= Array.new(@sources.size)
  end

  def from_tags
    tag_titles.each_with_index { |title, index| rows[index] = known_row(title) if title }
    @tags_name_songs = rows.any?
  end

  def from_position_or_filename
    by_filename = setlist.select { it[:filename] }.index_by { it[:filename] }
    @sources.each_with_index do |source, index|
      next if rows[index]
      entry = setlist.size == @sources.size ? setlist[index] : by_filename[as_mp3(source.filename)]
      rows[index] = take(entry) if entry && !used?(entry)
    end
  end

  def named_row(source, index)
    from_tag = -> { tag_titles[index] }
    from_notes = -> { notes_titles[source.filename].presence }
    lookups = @tags_name_songs ? [ from_tag, from_notes ] : [ from_notes, from_tag ]
    title = lookups.lazy.filter_map(&:call).first
    return unknown_row(basename(source)) if title.nil?
    known_row(title) || unknown_row(title.sub(SEGUE_MARK, "").presence || basename(source))
  end

  def known_row(title)
    [ title, title.sub(TRACK_NUMBER, "") ].uniq.each do |candidate|
      key = Admin::TitleKey.call(candidate)
      next if key.empty?
      id, song_title = catalog[key]
      entry = unused.find { Admin::TitleKey.call(it[:title]) == key } ||
              (id && unused.find { song_id(it) == id }) ||
              (id.nil? && shortened(key))
      return take(entry) if entry
      return { title: song_title, set: nil, song_ids: [ id ] } if id
    end
    nil
  end

  def unused
    setlist.reject { used?(it) }
  end

  def shortened(key)
    fits = unused.select do |entry|
      words = entry[:title].split
      (1...words.size).any? { [ words.first(it), words.last(it) ].any? { |part| Admin::TitleKey.call(part.join) == key } }
    end
    fits.first if fits.one?
  end

  def song_id(entry)
    entry[:song_id] || catalog[Admin::TitleKey.call(entry[:title])]&.first
  end

  def unknown_row(title)
    { title:, set: nil, song_ids: [] }
  end

  def take(entry)
    @used << entry
    id, song_title = catalog[Admin::TitleKey.call(entry[:title])] unless entry[:song_id]
    { title: song_title || entry[:title], set: entry[:set].presence, song_ids: [ entry[:song_id] || id ].compact }
  end

  def used?(entry)
    @used.any? { it.equal?(entry) }
  end

  def fill_sets
    placed = rows.pluck(:set)
    rows.each_with_index.map do |row, index|
      before = placed[0...index].compact.last
      after = placed[index..].compact.first if intro?(row)
      row.merge(set: row[:set] || after || before || DEFAULT_SET)
    end
  end

  def intro?(row)
    Admin::TitleKey.call(row[:title]).end_with?("intro")
  end

  def setlist
    @setlist ||= match&.tracks || []
  end

  def match
    ShowImporter::Matcher.call(date: @show.date.to_s, filenames: @sources.map { as_mp3(it.filename) })
  rescue ShowImporter::ShowInfo::NotFoundError
    nil
  end

  def catalog
    @catalog ||= begin
      songs = Song.pluck(:id, :title, :alias)
      by_alias = songs.select(&:third).to_h { |id, title, short| [ Admin::TitleKey.call(short), [ id, title ] ] }
      by_alias.merge(songs.to_h { |id, title, _| [ Admin::TitleKey.call(title), [ id, title ] ] })
    end
  end

  def tag_titles
    @tag_titles ||= begin
      titles = @sources.each_with_index.map { |source, index| tag_title(source, @tags[index]) }
      titles.size > 1 && titles.uniq.size == 1 ? titles.map { nil } : titles
    end
  end

  def tag_title(source, tags)
    title = tags.to_h["title"].to_s.strip
    key = Admin::TitleKey.call(title)
    title unless key.empty? || title.match?(PLACEHOLDER) || key == Admin::TitleKey.call(basename(source))
  end

  def notes_titles
    @notes_titles ||= begin
      unnamed = @sources.each_index.select { rows[it].nil? && !(@tags_name_songs && tag_titles[it]) }
      Admin::TaperNotesTitles.call(notes: @notes, filenames: @sources.values_at(*unnamed).map(&:filename))
    end
  end

  def basename(source)
    File.basename(source.filename, ".*")
  end

  def as_mp3(filename)
    "#{File.basename(filename, '.*')}.mp3"
  end
end
