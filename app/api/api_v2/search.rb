class ApiV2::Search < ApiV2::Base
  COVER_ART_PRELOAD = { cover_art_attachment: { blob: { variant_records: { image_attachment: :blob } } } }.freeze
  VENUE_PRELOADS = [ :venue_renames, { map_snapshot_attachment: :blob } ].freeze
  TRACK_PRELOADS = [
    { mp3_audio_attachment: :blob },
    { png_waveform_attachment: :blob },
    { track_tags: :tag },
    :songs,
    :songs_tracks
  ].freeze
  SHOW_PRELOADS = [
    :tour,
    { venue: VENUE_PRELOADS },
    { album_cover_attachment: :blob },
    { album_zip_attachment: :blob },
    COVER_ART_PRELOAD,
    { show_tags: :tag }
  ].freeze
  RESULT_PRELOADS = {
    exact_show: SHOW_PRELOADS,
    other_shows: SHOW_PRELOADS,
    tracks: [ *TRACK_PRELOADS, { show: SHOW_PRELOADS } ],
    venues: VENUE_PRELOADS,
    playlists: [ :user, { cover_art_track: { show: COVER_ART_PRELOAD } } ]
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
        liked_playlists_ids: fetch_liked_playlist_ids(results[:playlists])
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
        preload_associations(shows, { tracks: TRACK_PRELOADS })
      end
      loaded
    end

    def preload_associations(records, associations)
      return if associations.blank?
      ActiveRecord::Associations::Preloader.new(records:, associations:).call
    end
  end
end
