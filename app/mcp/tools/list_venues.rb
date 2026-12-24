module Tools
  class ListVenues < Base
    tool_name "list_venues"

    description Descriptions::BASE[:list_venues]

    annotations(read_only_hint: true, destructive_hint: false, open_world_hint: false)

    input_schema(
      properties: {
        city: { type: "string", description: "Filter by city name" },
        state: { type: "string", description: "Filter by state (e.g., 'NY', 'California')" },
        country: { type: "string", description: "Filter by country (e.g., 'USA', 'Germany')" },
        sort_by: {
          type: "string",
          enum: %w[name shows_count],
          description: "Sort by name (default) or shows_count"
        },
        sort_order: {
          type: "string",
          enum: %w[asc desc],
          description: "Sort order: asc (default for name) or desc (default for shows_count)"
        },
        limit: limit_property("venues", default: 50),
        offset: offset_property("venues")
      }
    )

    output_schema OutputSchemas::LIST_VENUES

    class << self
      def call(city: nil, state: nil, country: nil, sort_by: "name", sort_order: nil, limit: 50, offset: 0)
        sort_order ||= sort_by == "shows_count" ? "desc" : "asc"

        result = fetch_venues(city, state, country, sort_by, sort_order, limit, offset)
        success_response(result)
      end

      def fetch_venues(city, state, country, sort_by, sort_order, limit, offset)
        cache_key = McpHelpers.cache_key_for_collection("venues", {
          city:, state:, country:, sort_by:, sort_order:, limit:, offset:
        })

        Rails.cache.fetch(cache_key) do
          venues = Venue.all

          venues = venues.where("city ILIKE ?", "%#{city}%") if city
          venues = apply_state_filter(venues, state) if state
          venues = venues.where("country ILIKE ?", "%#{country}%") if country

          venues, page = page_of(apply_sort(venues, sort_by, sort_order), limit, offset)

          venue_list = venues.map do |venue|
            {
              name: venue.name,
              slug: venue.slug,
              url: venue.url,
              city: venue.city,
              state: venue.state,
              country: venue.country,
              location: venue.location,
              shows_count: venue.shows_count
            }
          end

          {
            **page,
            filters: { city:, state:, country: }.compact,
            venues: venue_list
          }
        end
      end

      private

      def apply_state_filter(venues, state)
        code = UsStates.code_for(state)
        code ? venues.where(state: code) : venues.where("state ILIKE ?", "%#{state}%")
      end

      def apply_sort(scope, sort_by, sort_order)
        direction = sort_order == "asc" ? :asc : :desc

        case sort_by
        when "shows_count"
          scope.order(shows_count: direction, id: :asc)
        else
          scope.order(name: direction, id: :asc)
        end
      end
    end
  end
end
