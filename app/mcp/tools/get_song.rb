module Tools
  class GetSong < Base
    tool_name "get_song"

    description Descriptions::BASE[:get_song]

    annotations(read_only_hint: true, destructive_hint: false, open_world_hint: false)

    input_schema(
      properties: {
        slug: { type: "string", description: "Song slug (e.g., 'tweezer', 'you-enjoy-myself'). Required unless random is true." },
        random: { type: "boolean", description: "Set to true for a random song (ignores slug)" },
        sort_by: {
          type: "string",
          enum: %w[date likes duration random],
          description: "Sort performances by date (default), likes, duration, or random"
        },
        sort_order: {
          type: "string",
          enum: %w[asc desc],
          description: "Sort order: asc or desc (default: desc)"
        },
        year: { type: "integer", description: "Only performances from this year (e.g., 1997)" },
        venue_slug: { type: "string", description: "Only performances at this venue (e.g., 'madison-square-garden')" },
        tour_slug: { type: "string", description: "Only performances on this tour (e.g., 'fall-tour-1997')" },
        tag_slug: { type: "string", description: "Only performances with this tag (e.g., 'jamcharts' for notable jams)" },
        limit: limit_property("performances", default: 25),
        offset: offset_property("performances")
      }
    )

    output_schema OutputSchemas::GET_SONG

    class << self
      def call(
        slug: nil,
        random: false,
        year: nil,
        venue_slug: nil,
        tour_slug: nil,
        tag_slug: nil,
        sort_by: "date",
        sort_order: "desc",
        limit: 25,
        offset: 0
      )
        return missing_identifier_response("slug") unless random || slug

        song = random ? random_song : Song.with_times_played.find_by(slug:)
        return not_found_response(Song, slug) unless song

        unknown_filter = unknown_filter_response(Venue => venue_slug, Tour => tour_slug, Tag => tag_slug)
        return unknown_filter if unknown_filter

        filters = { year:, venue_slug:, tour_slug:, tag_slug: }.compact
        success_response(fetch_song_data(song, filters, sort_by, sort_order, limit, offset))
      end

      private

      def random_song
        Song.with_times_played.where("plays.times_played > 0").order(Arel.sql("RANDOM()")).first
      end

      def fetch_song_data(song, filters, sort_by, sort_order, limit, offset)
        cache_key = McpHelpers.cache_key_for_collection(
          "songs/#{song.slug}",
          { **filters, sort_by:, sort_order:, limit:, offset: }
        )

        cache_unless_random(sort_by, cache_key) do
          performances = Track.played.joins(:songs).where(songs: { id: song.id })
          matches = apply_filters(performances, filters).includes(show: :venue)
          tracks, page = page_of(apply_sort(matches, sort_by, sort_order), limit, offset)

          {
            title: song.title,
            slug: song.slug,
            url: song.url,
            original: song.original,
            artist: song.artist,
            alias: song.alias,
            times_played: song.times_played,
            first_played: performances.minimum("shows.date")&.iso8601,
            last_played: performances.maximum("shows.date")&.iso8601,
            filters:,
            **page,
            performances: tracks.map { |track| build_performance(track) }
          }
        end
      end

      def build_performance(track)
        {
          date: track.show.date.iso8601,
          venue: track.show.venue_name,
          location: track.show.venue&.location,
          duration_ms: track.duration,
          duration_display: McpHelpers.format_duration(track.duration),
          likes: track.likes_count,
          set: track.set,
          show_url: track.show.url,
          track_url: track.url
        }
      end

      def apply_filters(tracks, filters)
        tracks = tracks.where("EXTRACT(YEAR FROM shows.date) = ?", filters[:year]) if filters[:year]
        tracks = tracks.where(shows: { venue_id: Venue.where(slug: filters[:venue_slug]) }) if filters[:venue_slug]
        tracks = tracks.where(shows: { tour_id: Tour.where(slug: filters[:tour_slug]) }) if filters[:tour_slug]
        tracks = tracks.where(id: Track.tagged_with(filters[:tag_slug]).select(:id)) if filters[:tag_slug]
        tracks
      end

      def apply_sort(scope, sort_by, sort_order)
        direction = sort_order == "asc" ? :asc : :desc

        case sort_by
        when "likes"
          scope.order(likes_count: direction, id: :asc)
        when "duration"
          scope.order(duration: direction, id: :asc)
        when "random"
          scope.order(Arel.sql("RANDOM()"))
        else
          scope.order("shows.date #{direction}, tracks.position")
        end
      end
    end
  end
end
