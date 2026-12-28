module Tools
  class GetTour < Base
    tool_name "get_tour"

    description Descriptions::BASE[:get_tour]

    annotations(read_only_hint: true, destructive_hint: false, open_world_hint: false)

    input_schema(
      properties: {
        slug: { type: "string", description: "Tour slug (e.g., 'fall-tour-1997', 'summer-tour-2023'). Required unless random is true." },
        random: { type: "boolean", description: "Set to true for a random tour (ignores slug)" }
      }
    )

    output_schema OutputSchemas::GET_TOUR

    class << self
      def call(slug: nil, random: false)
        return missing_identifier_response("slug") unless random || slug

        tour = random ? Tour.order(Arel.sql("RANDOM()")).first : Tour.find_by(slug:)
        return not_found_response(Tour, slug) unless tour

        result = fetch_tour_data(tour)
        success_response(result)
      end

      def fetch_tour_data(tour)
        Rails.cache.fetch(McpHelpers.cache_key_for_resource("tours", tour.slug)) do
          {
            name: tour.name,
            slug: tour.slug,
            starts_on: tour.starts_on.iso8601,
            ends_on: tour.ends_on.iso8601,
            shows_count: tour.shows_count,
            shows: tour.shows.published.includes(:venue).order(:date).map { |show| build_show_data(show) }
          }
        end
      end

      private

      def build_show_data(show)
        {
          date: show.date.iso8601,
          url: show.url,
          venue: show.venue_name,
          location: show.venue&.location,
          audio_status: show.audio_status
        }
      end
    end
  end
end
