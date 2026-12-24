require "rails_helper"

RSpec.describe "API v2 query counts" do
  let!(:user) { create(:user) }
  let(:song) { create(:song, title: "Tweezer") }
  let(:tour) { create(:tour) }
  let(:tracks) { [] }

  def attach_blob(record, name)
    blob = ActiveStorage::Blob.create!(
      key: SecureRandom.hex, filename: name, byte_size: 1, checksum: "x", service_name: "test"
    )
    ActiveStorage::Attachment.insert!(
      { name:, record_type: record.class.name, record_id: record.id, blob_id: blob.id }
    )
    blob
  end

  def attach_cover_art(show)
    blob = attach_blob(show, "cover_art")
    [ 256, 40 ].each do |size|
      variation = ActiveStorage::Variation.new(resize_to_limit: [ size, size ])
      attach_blob(blob.variant_records.create!(variation_digest: variation.digest), "image")
    end
  end

  def create_venue
    venue = create(:venue)
    attach_blob(venue, "map_snapshot")
    create(:venue_rename, venue:)
    venue
  end

  def create_full_track(show, position)
    track = create(:track, show:, position:, songs: [ song, create(:song) ])
    %w[mp3_audio png_waveform].each { attach_blob(track, it) }
    create(:track_tag, track:, tag: create(:tag))
    tracks << track
  end

  def create_full_show(date, tracks_count: 2)
    show = create(:show, date:, tour:, venue: create_venue)
    attach_cover_art(show)
    %w[album_cover album_zip].each { attach_blob(show, it) }
    create(:show_tag, show:, tag: create(:tag))
    tracks_count.times { create_full_track(show, it + 1) }
  end

  def queries_for(path)
    count_queries { get_api_authed(user, path) }.tap { expect(response).to have_http_status(:ok) }
  end

  shared_examples "a constant number of queries" do |path|
    it "does not depend on how many shows match" do
      create_full_show("1995-12-31")
      single = queries_for(path)
      %w[1996-12-31 1997-12-31].each { create_full_show(it) }
      expect(queries_for(path)).to eq(single)
    end
  end

  describe "GET /shows" do
    it_behaves_like "a constant number of queries", "/shows"
  end

  describe "GET /shows/day_of_year/:date" do
    it_behaves_like "a constant number of queries", "/shows/day_of_year/2026-12-31"
  end

  describe "GET /tracks" do
    it_behaves_like "a constant number of queries", "/tracks?song_slug=tweezer"
  end

  describe "GET /venues" do
    it_behaves_like "a constant number of queries", "/venues"
  end

  describe "GET /tours/:slug" do
    it "does not depend on how many shows are in the tour" do
      create_full_show("1995-12-31")
      single = queries_for("/tours/#{tour.slug}")
      %w[1996-12-31 1997-12-31].each { create_full_show(it) }
      expect(queries_for("/tours/#{tour.slug}")).to eq(single)
    end
  end

  describe "GET /years" do
    it "does not depend on how many years have cover art" do
      create_full_show("1995-06-30")
      single = queries_for("/years")
      %w[1996-08-15 1997-12-31].each { create_full_show(it) }
      expect(queries_for("/years")).to eq(single)
    end
  end

  describe "GET /reports/missing_content" do
    it "does not depend on how many shows are missing audio" do
      create(:show, audio_status: "missing")
      create(:show, audio_status: "partial")
      single = queries_for("/reports/missing_content")
      create_list(:show, 2, audio_status: "missing")
      create_list(:show, 2, audio_status: "partial")
      expect(queries_for("/reports/missing_content")).to eq(single)
    end
  end

  describe "a single show" do
    before do
      create_full_show("1995-12-31", tracks_count: 1)
      create_full_show("1996-12-31", tracks_count: 4)
    end

    it "is fetched by date with the same number of queries for any number of tracks" do
      expect(queries_for("/shows/1996-12-31")).to eq(queries_for("/shows/1995-12-31"))
    end

    it "is fetched at random with the same number of queries for any number of tracks" do
      short, long = Show.order(:date)
      long.update_column(:audio_status, "missing")
      single = queries_for("/shows/random")
      short.update_column(:audio_status, "missing")
      long.update_column(:audio_status, "complete")
      expect(queries_for("/shows/random")).to eq(single)
    end

    it "is included in a track with the same number of queries for any number of tracks" do
      expect(queries_for("/tracks/#{tracks.last.id}")).to eq(queries_for("/tracks/#{tracks.first.id}"))
    end
  end

  describe "playlists" do
    before { %w[1995-12-31 1996-12-31 1997-12-31].each { create_full_show(it) } }

    def create_playlist(slug, playlist_tracks)
      Playlist.create!(
        name: slug, slug:, published: true, user: create(:user),
        playlist_tracks_attributes: playlist_tracks.map.with_index(1) { |track, position| { track:, position: } }
      )
    end

    it "are listed with the same number of queries for any number of playlists" do
      create_playlist("first-playlist", tracks.first(2))
      single = queries_for("/playlists")
      create_playlist("second-playlist", tracks.last(2))
      create_playlist("third-playlist", tracks)
      expect(queries_for("/playlists")).to eq(single)
    end

    it "are fetched by slug with the same number of queries for any number of tracks" do
      create_playlist("short-playlist", tracks.first(2))
      create_playlist("long-playlist", tracks)
      expect(queries_for("/playlists/long-playlist")).to eq(queries_for("/playlists/short-playlist"))
    end
  end
end
