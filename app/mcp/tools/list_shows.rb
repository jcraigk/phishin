module Tools
  class ListShows < Base
    tool_name "list_shows"

    description Descriptions::BASE[:list_shows]

    annotations(read_only_hint: true, destructive_hint: false, open_world_hint: false)

    input_schema(
      properties: {
        year: { type: "integer", description: "Filter by year (e.g., 1997)" },
        start_date: { type: "string", description: "Start date for range filter (YYYY-MM-DD)" },
        end_date: { type: "string", description: "End date for range filter (YYYY-MM-DD)" },
        tour_slug: { type: "string", description: "Filter by tour slug (e.g., 'fall-tour-1997')" },
        venue_slug: { type: "string", description: "Filter by venue slug (e.g., 'madison-square-garden')" },
        sort_by: {
          type: "string",
          enum: %w[date likes duration random],
          description: "Sort by date (default), likes, duration, or random"
        },
        sort_order: {
          type: "string",
          enum: %w[asc desc],
          description: "Sort order: asc (default for date) or desc"
        },
        limit: limit_property("shows", default: 50),
        offset: offset_property("shows")
      }
    )

    output_schema OutputSchemas::LIST_SHOWS

    class << self
      def call(
        year: nil,
        start_date: nil,
        end_date: nil,
        tour_slug: nil,
        venue_slug: nil,
        sort_by: "date",
        sort_order: nil,
        limit: 50,
        offset: 0
      )
        filters = { year:, start_date:, end_date:, tour_slug:, venue_slug: }.compact
        if filters.empty?
          message = "At least one filter required: year, start_date, end_date, tour_slug, or venue_slug"
          return error_response(message, type: "missing_parameter")
        end

        invalid = %i[start_date end_date].find { |key| filters[key] && !iso_date?(filters[key]) }
        return error_response("#{invalid} must be a valid date in YYYY-MM-DD format", type: "invalid_date") if invalid

        unknown_filter = unknown_filter_response(Venue => venue_slug, Tour => tour_slug)
        return unknown_filter if unknown_filter

        sort_order ||= sort_by == "date" ? "asc" : "desc"
        result = fetch_shows(filters, sort_by, sort_order, limit, offset)
        return error_response("No shows found", type: "no_results") if result[:total].zero?

        success_response(result)
      end

      private

      def iso_date?(value)
        Date.strptime(value, "%Y-%m-%d").present?
      rescue Date::Error
        false
      end

      def fetch_shows(filters, sort_by, sort_order, limit, offset)
        cache_key = McpHelpers.cache_key_for_collection("shows", { **filters, sort_by:, sort_order:, limit:, offset: })

        cache_unless_random(sort_by, cache_key) do
          shows, page = page_of(apply_sort(build_query(**filters), sort_by, sort_order), limit, offset)

          { **page, filters:, shows: shows.map { |show| build_show_data(show) } }
        end
      end

      def build_query(year: nil, start_date: nil, end_date: nil, tour_slug: nil, venue_slug: nil)
        shows = Show.published.includes(:venue, :tour)

        shows = shows.where("EXTRACT(YEAR FROM date) = ?", year) if year
        shows = shows.where("date >= ?", start_date) if start_date
        shows = shows.where("date <= ?", end_date) if end_date
        shows = shows.where(tour_id: Tour.where(slug: tour_slug)) if tour_slug
        shows = shows.where(venue_id: Venue.where(slug: venue_slug)) if venue_slug

        shows
      end

      def build_show_data(show)
        {
          date: show.date.iso8601,
          url: show.url,
          venue: show.venue_name,
          venue_url: show.venue&.url,
          location: show.venue&.location,
          tour: show.tour&.name,
          duration_ms: show.duration,
          duration_display: McpHelpers.format_duration(show.duration),
          likes: show.likes_count,
          audio_status: show.audio_status
        }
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
          scope.order(date: direction)
        end
      end
    end
  end
end
