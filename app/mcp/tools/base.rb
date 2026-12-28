module Tools
  class Base < MCP::Tool
    MAX_LIMIT = 250
    MAX_SUGGESTIONS = 5
    MIN_CONTAINED_LENGTH = 3

    class << self
      def limit_property(noun, default:)
        {
          type: "integer",
          minimum: 1,
          maximum: MAX_LIMIT,
          description: "Max #{noun} to return (default: #{default}, max: #{MAX_LIMIT})"
        }
      end

      def offset_property(noun)
        {
          type: "integer",
          minimum: 0,
          description: "Number of #{noun} to skip, for paging when has_more is true (default: 0)"
        }
      end

      private

      def success_response(result)
        MCP::Tool::Response.new([ { type: "text", text: result.to_json } ], structured_content: result)
      end

      def error_response(message, type:)
        MCP::Tool::Response.new([ { type: "text", text: "Error: #{message}" } ], error: true, meta: { error_type: type })
      end

      def missing_identifier_response(param)
        error_response("Provide #{param}, or set random to true", type: "missing_parameter")
      end

      def not_found_response(model, slug, scope: model.all)
        slug_not_found_response(model.name, slug, scope.pluck(:slug))
      end

      def slug_not_found_response(label, slug, candidates)
        suggestions = suggest(slug, candidates)
        message = "#{label} not found: '#{slug}'."
        message += " Did you mean: #{suggestions.join(', ')}?" if suggestions.any?
        error_response("#{message} Use search to look up slugs.", type: "not_found")
      end

      def show_not_found_response(date)
        nearest = [ Show.previous_show_date(date), Show.next_show_date(date) ].compact.map(&:iso8601)
        message = "Show not found on #{date.iso8601}."
        message += " Nearest shows: #{nearest.join(' and ')}." if nearest.any?
        error_response(message, type: "not_found")
      end

      def unknown_filter_response(slugs_by_model)
        model, slug = slugs_by_model.compact.find { |model, slug| !model.exists?(slug:) }
        not_found_response(model, slug) if model
      end

      def suggest(slug, candidates)
        term = slug.to_s.parameterize
        close = DidYouMean::SpellChecker.new(dictionary: candidates).correct(term)
        containing = term.length < MIN_CONTAINED_LENGTH ? [] : candidates.select { |c| (term.split("-") - c.split("-")).empty? }
        (close + containing.sort_by(&:length)).uniq.first(MAX_SUGGESTIONS)
      end

      def cache_unless_random(sort_by, cache_key, &)
        sort_by == "random" ? yield : Rails.cache.fetch(cache_key, &)
      end

      def page_of(scope, limit, offset)
        total = scope.except(:order, :includes, :select).count(:all)
        records = scope.limit(limit).offset(offset).to_a
        [ records, { total:, offset:, has_more: offset + records.size < total } ]
      end
    end
  end
end
