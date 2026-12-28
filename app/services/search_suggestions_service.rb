class SearchSuggestionsService < ApplicationService
  option :term
  option :scope, default: proc { "all" }
  option :audio_status, default: proc { "any" }

  MIN_TERM_LENGTH = 2
  LIMIT_PER_TYPE = 5
  LIMIT_SINGLE_TYPE = 8
  TYPES = %w[shows songs venues tags playlists]
  PARTIAL_ISO_DATE = /\A\d{4}-\d{1,2}(?:-\d?)?\z/
  VENUE_RENAMES_SQL = "(SELECT STRING_AGG(venue_renames.name, ' ') FROM venue_renames WHERE venue_renames.venue_id = venues.id)"

  def call
    return [] if text.length < MIN_TERM_LENGTH
    types.flat_map { |type| send(:"#{type}_suggestions") }
  end

  private

  def text
    @text ||= term.to_s.strip
  end

  def types
    scope == "all" ? TYPES : TYPES & [ scope ]
  end

  def limit
    scope == "all" ? LIMIT_PER_TYPE : LIMIT_SINGLE_TYPE
  end

  def with_audio_only?
    audio_status == "complete_or_partial"
  end

  def shows_suggestions
    matching_shows.map do |show|
      date = show.date.iso8601
      suggestion("show", date, "#{show.venue_name}, #{show.venue.location}", "/#{date}")
    end
  end

  def matching_shows
    shows = Show.published.audio_status_filter(audio_status).includes(:venue).limit(limit)
    if text.match?(PARTIAL_ISO_DATE)
      shows.where("TO_CHAR(shows.date, 'YYYY-MM-DD') LIKE ?", "#{text}%").order(:date)
    elsif (date = ShowDateParser.call(text))
      shows.on_day_of_year(date.month, date.day)
           .in_order_of(:date, [ date ], filter: false)
           .order(date: :desc)
    else
      []
    end
  end

  def songs_suggestions
    count_column = with_audio_only? ? "tracks_with_audio_count" : "tracks_count"
    songs = with_audio_only? ? Song.where("songs.tracks_with_audio_count > 0") : Song.all
    ranked(songs, %w[songs.title songs.alias], "songs.#{count_column} DESC, songs.title").map do |song|
      suggestion("song", song.title, song.alias.presence, "/songs/#{song.slug}")
    end
  end

  def venues_suggestions
    count_column = with_audio_only? ? "shows_with_audio_count" : "shows_count"
    venues = with_audio_only? ? Venue.where("venues.shows_with_audio_count > 0") : Venue.all
    columns = [ "venues.name", "venues.abbrev", VENUE_RENAMES_SQL, "venues.city", "venues.state" ]
    ranked(venues.includes(:venue_renames), columns, "venues.#{count_column} DESC, venues.name").map do |venue|
      suggestion("venue", venue.name, venue_detail(venue), "/venues/#{venue.slug}")
    end
  end

  def venue_detail(venue)
    return venue.location if includes_text?(venue.name)
    former_name = venue.other_names.find { |name| includes_text?(name) }
    former_name ? "#{venue.location} (#{former_name})" : venue.location
  end

  def includes_text?(value)
    value.downcase.include?(text.downcase)
  end

  def tags_suggestions
    ranked(Tag.all, %w[tags.name], "tags.tracks_count + tags.shows_count DESC, tags.name").map do |tag|
      page = tag.tracks_count.zero? && tag.shows_count.positive? ? "show-tags" : "track-tags"
      suggestion("tag", tag.name, nil, "/#{page}/#{tag.slug}")
    end
  end

  def playlists_suggestions
    playlists = Playlist.published.includes(:user)
    ranked(playlists, %w[playlists.name], "playlists.likes_count DESC, playlists.name").map do |playlist|
      suggestion("playlist", playlist.name, "by #{playlist.user.username}", "/play/#{playlist.slug}")
    end
  end

  def ranked(relation, columns, tiebreaker)
    escaped = ActiveRecord::Base.sanitize_sql_like(text)
    starts, word_starts, contains = [ "#{escaped}%", "% #{escaped}%", "%#{escaped}%" ].map { |pattern| any_column_matches(columns, pattern) }
    rank = "CASE WHEN #{starts} THEN 0 WHEN #{word_starts} THEN 1 ELSE 2 END"
    relation.where(contains).order(Arel.sql("#{rank}, #{tiebreaker}")).limit(limit)
  end

  def any_column_matches(columns, pattern)
    quoted = ActiveRecord::Base.connection.quote(pattern)
    columns.map { |column| "#{column} ILIKE #{quoted}" }.join(" OR ")
  end

  def suggestion(type, title, detail, path)
    { type:, title:, detail:, path: }
  end
end
