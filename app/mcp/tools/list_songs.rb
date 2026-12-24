module Tools
  class ListSongs < Base
    tool_name "list_songs"

    description Descriptions::BASE[:list_songs]

    annotations(read_only_hint: true, destructive_hint: false, open_world_hint: false)

    input_schema(
      properties: {
        song_type: {
          type: "string",
          enum: %w[all original cover],
          description: "Filter by song type: all (default), original, or cover"
        },
        sort_by: {
          type: "string",
          enum: %w[name times_played],
          description: "Sort by name (default) or times_played"
        },
        sort_order: {
          type: "string",
          enum: %w[asc desc],
          description: "Sort order: asc (default for name) or desc (default for times_played)"
        },
        min_plays: {
          type: "integer",
          description: "Minimum number of performances (filters out rarely played songs)"
        },
        limit: limit_property("songs", default: 50),
        offset: offset_property("songs")
      }
    )

    output_schema OutputSchemas::LIST_SONGS

    class << self
      def call(song_type: "all", sort_by: "name", sort_order: nil, min_plays: nil, limit: 50, offset: 0)
        sort_order ||= sort_by == "times_played" ? "desc" : "asc"

        result = fetch_songs(song_type, sort_by, sort_order, min_plays, limit, offset)
        success_response(result)
      end

      def fetch_songs(song_type, sort_by, sort_order, min_plays, limit, offset)
        cache_key = McpHelpers.cache_key_for_collection("songs", {
          song_type:, sort_by:, sort_order:, min_plays:, limit:, offset:
        })

        Rails.cache.fetch(cache_key) do
          songs = Song.with_times_played

          case song_type
          when "original"
            songs = songs.where(original: true)
          when "cover"
            songs = songs.where(original: false)
          end

          songs = songs.where("COALESCE(plays.times_played, 0) >= ?", min_plays) if min_plays

          direction = sort_order == "desc" ? :desc : :asc

          songs = case sort_by
          when "times_played"
            songs.order("times_played #{direction}, songs.title")
          else
            songs.order(title: direction)
          end

          songs, page = page_of(songs, limit, offset)

          song_list = songs.map do |song|
            {
              title: song.title,
              slug: song.slug,
              original: song.original,
              artist: song.artist,
              times_played: song.times_played,
              url: song.url
            }
          end

          {
            **page,
            songs: song_list
          }
        end
      end
    end
  end
end
