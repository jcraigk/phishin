require "rails_helper"

RSpec.describe "API v2 query counts" do
  include FullShowHelpers

  let!(:user) { create(:user) }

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
      expect(queries_for("/tracks/#{Track.last.id}")).to eq(queries_for("/tracks/#{Track.first.id}"))
    end
  end

  describe "playlists" do
    before { %w[1995-12-31 1996-12-31 1997-12-31].each { create_full_show(it) } }

    it "are listed with the same number of queries for any number of playlists" do
      create_playlist("first-playlist", Track.first(2))
      single = queries_for("/playlists")
      create_playlist("second-playlist", Track.last(2))
      create_playlist("third-playlist", Track.order(:id))
      expect(queries_for("/playlists")).to eq(single)
    end

    it "are fetched by slug with the same number of queries for any number of tracks" do
      create_playlist("short-playlist", Track.first(2))
      create_playlist("long-playlist", Track.order(:id))
      expect(queries_for("/playlists/long-playlist")).to eq(queries_for("/playlists/short-playlist"))
    end
  end
end
