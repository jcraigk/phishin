module Tools
  class Stats < Base
    PARAMS_BY_STAT_TYPE = {
      "gaps" => %i[min_gap min_plays],
      "transitions" => %i[song_slug direction],
      "set_positions" => %i[song_slug position set year year_range tour_slug venue_slug state],
      "geographic" => %i[geo_type state],
      "co_occurrence" => %i[song_slug song_b_slug],
      "song_frequency" => %i[song_slug year year_range tour_slug venue_slug state]
    }.freeze

    tool_name "stats"

    description Descriptions::BASE[:stats]

    annotations(read_only_hint: true, destructive_hint: false, open_world_hint: false)

    input_schema(
      properties: {
        stat_type: {
          type: "string",
          enum: %w[gaps transitions set_positions geographic co_occurrence song_frequency],
          description: "Which statistic to compute. This selects the analysis and determines which other " \
                       "parameters apply; each parameter below notes the stat_type(s) that accept it, and others reject it."
        },
        song_slug: {
          type: "string",
          description: "Song slug. Required when stat_type is 'co_occurrence' (the primary song). " \
                       "Optional for 'transitions', 'set_positions', and 'song_frequency' to scope results to one song."
        },
        song_b_slug: {
          type: "string",
          description: "Second song slug. Used only by 'co_occurrence': when provided, compares this song " \
                       "against song_slug; when omitted, returns song_slug's most common pairings."
        },
        venue_slug: {
          type: "string",
          description: "Venue slug filter. Used by 'song_frequency' and 'set_positions'."
        },
        year: {
          type: "integer",
          description: "Filter to a single year. Used by 'song_frequency' and 'set_positions'. " \
                       "Mutually exclusive with year_range; if both are given, year takes precedence."
        },
        year_range: {
          type: "array",
          items: { type: "integer" },
          minItems: 2,
          maxItems: 2,
          description: "Inclusive year range as exactly two integers: [start_year, end_year]. " \
                       "Used by 'song_frequency' and 'set_positions'. Ignored when year is provided."
        },
        tour_slug: {
          type: "string",
          description: "Tour slug filter. Used by 'song_frequency' and 'set_positions'."
        },
        state: {
          type: "string",
          description: "US state code or name (e.g., 'CO' or 'Colorado'). Required when stat_type is 'geographic' and geo_type is " \
                       "'never_played' or 'state_debuts'. Also a filter for 'song_frequency' and 'set_positions'."
        },
        min_gap: {
          type: "integer",
          description: "Minimum show gap for bustout queries. Used only by 'gaps'."
        },
        min_plays: {
          type: "integer",
          description: "Minimum times played to include (default: 2). Used only by 'gaps'."
        },
        position: {
          type: "string",
          enum: %w[opener closer encore],
          description: "Set position filter. Used only by 'set_positions', which needs position, song_slug, or both."
        },
        set: {
          type: "string",
          enum: %w[1 2 3 4],
          description: "Set number for opener/closer analysis (default: 1 for openers, 2 for closers). " \
                       "Used only by 'set_positions'."
        },
        direction: {
          type: "string",
          enum: %w[before after],
          description: "Transition direction (default: after). Used only by 'transitions'."
        },
        geo_type: {
          type: "string",
          enum: %w[state_frequency never_played state_debuts],
          description: "Geographic analysis type (default: state_frequency). Used only by 'geographic'. " \
                       "'never_played' and 'state_debuts' additionally require state."
        },
        limit: limit_property("results", default: 25)
      },
      required: [ "stat_type" ],
      allOf: [
        {
          # co_occurrence cannot run without a primary song
          if: { properties: { stat_type: { const: "co_occurrence" } }, required: [ "stat_type" ] },
          then: { required: [ "song_slug" ] }
        },
        {
          # these geographic reports are scoped to a single state
          if: {
            properties: { stat_type: { const: "geographic" }, geo_type: { enum: %w[never_played state_debuts] } },
            required: [ "stat_type", "geo_type" ]
          },
          then: { required: [ "state" ] }
        }
      ]
    )

    output_schema OutputSchemas::STATS

    class << self
      def call(stat_type:, limit: 25, **options)
        filters = options.except(:server_context)
        invalid = invalid_filter_response(stat_type, filters)
        return invalid if invalid

        filters[:state] = UsStates.code_for(filters[:state]) || filters[:state] if filters[:state]
        if unknown_state?(filters[:state])
          return error_response("No shows found in state '#{filters[:state]}'. Use a US state code or name.", type: "not_found")
        end

        result = fetch_stats(stat_type, { **filters, limit: })
        result[:error] ? error_response(result[:error], type: "missing_parameter") : success_response(result)
      end

      private

      def invalid_filter_response(stat_type, filters)
        accepted = PARAMS_BY_STAT_TYPE.fetch(stat_type)
        rejected = filters.keys - accepted
        if rejected.any?
          message = "#{stat_type} does not accept #{rejected.join(', ')}. It accepts: #{[ *accepted, :limit ].join(', ')}."
          return error_response(message, type: "unsupported_parameter")
        end

        unknown_filter_response(Venue => filters[:venue_slug], Tour => filters[:tour_slug], Song => filters[:song_slug]) ||
          unknown_filter_response(Song => filters[:song_b_slug])
      end

      def unknown_state?(state)
        state && !Show.published.joins(:venue).exists?(venues: { state: })
      end

      def fetch_stats(stat_type, filters)
        cache_key = McpHelpers.cache_key_for_collection("stats/#{stat_type}", filters)

        Rails.cache.fetch(cache_key) do
          PerformanceAnalysisService.call(analysis_type: stat_type, filters:)
        end
      end
    end
  end
end
