require "rails_helper"

RSpec.describe "API v2 Search" do
  include ApiHelper

  let!(:user) { create(:user) }
  let!(:venue) do
    create(
      :venue,
      name: "Madison Square Garden",
      city: "New York",
      state: "NY",
      country: "USA",
      slug: "madison-square-garden"
    )
  end
  let!(:show) { create(:show, date: "2022-01-01", venue:) }
  let!(:tag) { create(:tag, name: "Classic") }
  let(:song) { create(:song, title: "Sample Song") }
  let(:tour) { create(:tour, name: "Winter Tour 2022") }
  let(:show_tag) { create(:show_tag, show:, tag:) }
  let(:track_tag) { create(:track_tag, track: create(:track, show:), tag:) }

  before do
    song
    tour
    show_tag
    track_tag
  end

  def create_tagged_show(date)
    show = create(:show, date:, venue: create(:venue), tour:)
    create(:show_tag, show:, tag: create(:tag), notes: "Page on keytar")
    2.times do |i|
      track = create(:track, show:, position: i + 1, songs: [ create(:song) ])
      create(:track_tag, track:, tag:, notes: "keytar")
    end
  end

  describe "GET /search" do
    context "when searching by term" do
      it "returns search results for venues" do
        get_api_authed(user, "/search/Madison")
        expect(response).to have_http_status(:ok)

        json = JSON.parse(response.body, symbolize_names: true)
        expect(json[:venues]).to include(a_hash_including(slug: "madison-square-garden"))
      end

      it "returns shows by exact date" do
        get_api_authed(user, "/search/2022-01-01")
        expect(response).to have_http_status(:ok)

        json = JSON.parse(response.body, symbolize_names: true)
        expect(json[:exact_show]).to include(date: "2022-01-01")
      end

      it "returns songs matching the term" do
        get_api_authed(user, "/search/Sample%20Song")
        expect(response).to have_http_status(:ok)

        json = JSON.parse(response.body, symbolize_names: true)
        expect(json[:songs]).to include(a_hash_including(title: "Sample Song"))
      end

      it "returns songs when the term contains periods" do
        create(:song, title: "Mr. P.C.")
        get_api_authed(user, "/search/Mr.%20P")
        expect(response).to have_http_status(:ok)

        json = JSON.parse(response.body, symbolize_names: true)
        expect(json[:songs]).to include(a_hash_including(title: "Mr. P.C."))
      end

      it "returns empty arrays for no matches" do
        get_api_authed(user, "/search/NonExistent")
        expect(response).to have_http_status(:ok)

        json = JSON.parse(response.body, symbolize_names: true)
        expect(json[:venues]).to eq([])
        expect(json[:exact_show]).to be_nil
        expect(json[:songs]).to eq([])
      end

      it "runs the same number of queries no matter how many shows match" do
        create_tagged_show("1995-12-31")
        single = count_queries { get_api_authed(user, "/search/keytar") }
        %w[1996-12-31 1997-12-31].each { |date| create_tagged_show(date) }
        expect(count_queries { get_api_authed(user, "/search/keytar") }).to eq(single)
      end

      it "serves repeat searches from the cache without querying again" do
        allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
        create_tagged_show("1995-12-31")
        get_api("/search/keytar")
        first_body = response.body
        queries = count_queries { get_api("/search/keytar") }
        expect([ response.body, queries ]).to eq([ first_body, 0 ])
      end

      it "marks playlists the user has liked" do
        playlist = create(:playlist, name: "Sample Playlist")
        create(:like, user:, likable: playlist)
        get_api_authed(user, "/search/Sample")
        expect(JSON.parse(response.body)["playlists"].sole["liked_by_user"]).to be(true)
      end

      it "includes each show's tracks by default" do
        create_tagged_show("1995-12-31")
        get_api("/search/1995-12-31")
        expect(JSON.parse(response.body).dig("exact_show", "tracks").size).to eq(2)
      end

      it "leaves out each show's tracks on request" do
        create_tagged_show("1995-12-31")
        get_api("/search/1995-12-31", params: { exclude_show_tracks: true })
        expect(JSON.parse(response.body)["exact_show"]).not_to have_key("tracks")
      end

      it "returns a 400 error when the term is too short" do
        get_api_authed(user, "/search/Ma")
        expect(response).to have_http_status(:bad_request)

        json = JSON.parse(response.body, symbolize_names: true)
        expect(json[:message]).to eq("Term too short")
      end
    end
  end
end
