class ApiV2::Search < ApiV2::Base
  RESULT_PRELOADS = {
    exact_show: ApiV2::Preloads::SHOW,
    other_shows: ApiV2::Preloads::SHOW,
    tracks: ApiV2::Preloads::TRACK_WITH_SHOW,
    venues: ApiV2::Preloads::VENUE,
    playlists: ApiV2::Preloads::PLAYLIST
  }.freeze

  resource :search do
    desc "Search the database" do
      detail \
        "Perform a text based search across " \
        "shows, tracks, songs, venues, and tags."
      success ApiV2::Entities::SearchResults
      failure [ [ 400, "Bad Request", ApiV2::Entities::ApiResponse ] ]
    end

    params do
      use :audio_status
      requires :term,
               type: String,
               desc: "Search term (at least 3 characters long)"
      optional :scope,
               type: String,
               values: SearchService::SCOPES,
               default: "all",
               desc: "Specifies the area of the site to search"
      optional :exclude_show_tracks,
               type: Grape::API::Boolean,
               default: false,
               desc: "Leave out the track list of each matching show for a smaller, faster response"
    end

    get ":term", requirements: { term: /.+/ } do
      return error!({ message: "Term too short" }, 400) if params[:term].length < 3
      results = fetch_results

      all_matched_shows = (Array(results[:exact_show]) + Array(results[:other_shows])).compact

      present \
        results,
        with: ApiV2::Entities::SearchResults,
        exclude_tracks: params[:exclude_show_tracks],
        liked_track_ids: fetch_liked_track_ids(results[:tracks]),
        liked_show_ids: fetch_liked_show_ids(all_matched_shows),
        liked_playlist_ids: fetch_liked_playlist_ids(results[:playlists])
    end
  end

  helpers do
    def fetch_results
      term, scope, audio_status, exclude_show_tracks =
        params.values_at(:term, :scope, :audio_status, :exclude_show_tracks)
      cache_path = "search/#{term}/#{scope}/#{audio_status}#{'/exclude_show_tracks' if exclude_show_tracks}"
      Rails.cache.fetch(cache_key_for_custom(cache_path)) do
        load_results(SearchService.call(term:, scope:, audio_status:), exclude_show_tracks)
      end
    end

    def load_results(results, exclude_show_tracks)
      loaded = results.to_h do |key, value|
        records = Array(value)
        preload_associations(records, RESULT_PRELOADS[key])
        [ key, key == :exact_show ? value : records ]
      end
      unless exclude_show_tracks
        shows = [ loaded[:exact_show], *loaded[:other_shows] ].compact
        preload_associations(shows, { tracks: ApiV2::Preloads::TRACK })
      end
      loaded
    end

    def preload_associations(records, associations)
      return if associations.blank?
      ActiveRecord::Associations::Preloader.new(records:, associations:).call
    end
  end
end
