class ApiV2::SearchSuggestions < ApiV2::Base
  resource :search_suggestions do
    desc "Suggest matches for a partly typed search term" do
      detail \
        "Returns a short, ranked list of shows (by date), songs, venues, tags, " \
        "and playlists for use in auto-complete. Terms shorter than 2 characters " \
        "return an empty list."
      success ApiV2::Entities::SearchSuggestion
      failure [ [ 400, "Bad Request", ApiV2::Entities::ApiResponse ] ]
    end

    params do
      use :audio_status
      requires :term,
               type: String,
               desc: "Partly typed search term"
      optional :scope,
               type: String,
               values: SearchService::SCOPES,
               default: "all",
               desc: "Specifies the area of the site to search"
    end

    get do
      { suggestions: ApiV2::Entities::SearchSuggestion.represent(suggestions) }
    end
  end

  helpers do
    def suggestions
      term = params[:term].strip.downcase
      scope, audio_status = params.values_at(:scope, :audio_status)
      Rails.cache.fetch(cache_key_for_custom("search_suggestions/#{term}/#{scope}/#{audio_status}")) do
        SearchSuggestionsService.call(term:, scope:, audio_status:)
      end
    end
  end
end
