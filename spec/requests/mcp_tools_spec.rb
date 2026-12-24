require "rails_helper"

RSpec.describe "MCP tools" do
  let(:venue) { create(:venue, name: "Hampton Coliseum", city: "Hampton", state: "VA") }
  let(:tour) { create(:tour, name: "Fall Tour 1997", starts_on: "1997-11-13", ends_on: "1997-12-13") }
  let(:song) { create(:song, title: "Tweezer") }

  def post_rpc(rpc_method, params = {}, client: nil)
    post(
      [ "/mcp", client ].compact.join("/"),
      params: { jsonrpc: "2.0", method: rpc_method, params:, id: 1 }.to_json,
      headers: { "Content-Type" => "application/json" }
    )
    response.parsed_body
  end

  def call_tool(name, arguments = {}, client: nil)
    post_rpc("tools/call", { name:, arguments: }, client:)["result"]
  end

  def data_from(name, arguments = {}, client: nil)
    JSON.parse(call_tool(name, arguments, client:).dig("content", 0, "text"))
  end

  def error_from(name, arguments = {})
    result = call_tool(name, arguments)
    expect(result["isError"]).to be(true)
    result.dig("content", 0, "text")
  end

  def create_performance(date, title: song.title, **show_attrs)
    show = create(:show, date:, venue:, tour:, **show_attrs)
    create(:track, show:, title:, position: 1, set: "1", songs: [ song ])
  end

  describe "output schemas" do
    let(:sample_arguments) do
      {
        "get_audio_track" => { slug: "1997-11-22/tweezer" },
        "get_playlist" => { slug: "best-jams" },
        "get_show" => { date: "1997-11-22" },
        "get_song" => { slug: "tweezer" },
        "get_tag" => { slug: "jamcharts", type: "track" },
        "get_tour" => { slug: "fall-tour-1997" },
        "get_venue" => { slug: "hampton-coliseum" },
        "list_shows" => { year: 1997 },
        "search" => { query: "tweezer" },
        "stats" => { stat_type: "song_frequency" }
      }
    end

    before do
      track = create_performance("1997-11-22")
      create(:track_tag, track:, tag: create(:tag, name: "Jamcharts"))
      create(:playlist, name: "Best Jams", slug: "best-jams")
    end

    [ nil, "openai", "anthropic" ].each do |client|
      it "are declared only where matching structured content is returned on #{client || 'default'}" do
        post_rpc("tools/list", client:).dig("result", "tools").each do |tool|
          name, schema = tool.values_at("name", "outputSchema")
          result = call_tool(name, sample_arguments.fetch(name, {}), client:)
          expect(result["isError"]).to be(false), "#{name}: #{result}"
          expect(result.key?("structuredContent")).to eq(schema.present?), name
          next unless schema
          expect { MCP::Tool::OutputSchema.new(schema.deep_symbolize_keys).validate_result(result["structuredContent"]) }.not_to raise_error
        end
      end
    end
  end

  describe "get_playlist" do
    it "reports the song with the lowest ID for tracks with several songs" do
      first, second = create_list(:song, 2)
      track = create_performance("1997-11-22")
      track.update!(songs: [ second, first ])
      playlist = create(:playlist, name: "Best Jams", slug: "best-jams")
      playlist.playlist_tracks.order(:position).first.update_column(:track_id, track.id)
      expect(data_from("get_playlist", { slug: "best-jams" }).dig("tracks", 0, "song_slug")).to eq(first.slug)
    end
  end

  describe "get_audio_track" do
    it "returns the audio URL on the default endpoint" do
      track = create_performance("1997-11-22")
      track.mp3_audio.attach(io: StringIO.new("audio"), filename: "tweezer.mp3", content_type: "audio/mpeg")
      expect(data_from("get_audio_track", { slug: "1997-11-22/tweezer" })["mp3_url"]).to eq(track.reload.mp3_url)
    end

    it "suggests tracks from the same show" do
      create_performance("1997-11-22")
      expect(error_from("get_audio_track", { slug: "1997-11-22/twezer" })).to include("Track not found", "1997-11-22/tweezer")
    end
  end

  describe "random sorting" do
    let(:cache) { ActiveSupport::Cache::MemoryStore.new }

    before do
      allow(Rails).to receive(:cache).and_return(cache)
      create(:track_tag, track: create_performance("1997-11-22"), tag: create(:tag, name: "Jamcharts"))
    end

    it "is not cached by get_tag" do
      args = { slug: "jamcharts", type: "track", sort_by: "random" }
      call_tool("get_tag", args)
      create(:track_tag, track: create_performance("1997-11-23"), tag: Tag.first)
      expect(data_from("get_tag", args)["tracks"].size).to eq(2)
    end

    it "is not cached by get_tag for shows" do
      args = { slug: "jamcharts", type: "show", sort_by: "random" }
      call_tool("get_tag", args)
      create(:show_tag, show: Show.first, tag: Tag.first)
      expect(data_from("get_tag", args)["shows"].size).to eq(1)
    end

    it "is not cached by get_song" do
      args = { slug: "tweezer", sort_by: "random" }
      call_tool("get_song", args)
      create_performance("1997-11-23")
      expect(data_from("get_song", args)["performances"].size).to eq(2)
    end

    it "still caches stats" do
      call_tool("stats", { stat_type: "song_frequency" })
      create_performance("1997-11-23")
      expect(data_from("stats", { stat_type: "song_frequency" }).dig("songs", 0, "times_played")).to eq(1)
    end

    it "still caches other sorts" do
      call_tool("get_song", { slug: "tweezer" })
      create_performance("1997-11-23")
      expect(data_from("get_song", { slug: "tweezer" })["performances"].size).to eq(1)
    end
  end

  describe "paging" do
    before do
      %w[1997-11-21 1997-11-22 1997-11-23].each { |date| create_performance(date) }
      tag = create(:tag, name: "Jamcharts")
      Track.find_each { |track| create(:track_tag, track:, tag:) }
      create_list(:playlist, 3, tracks_count: 2)
      create_list(:song, 2)
      create_list(:venue, 2)
    end

    {
      "list_shows" => [ { year: 1997 }, "shows" ],
      "get_song" => [ { slug: "tweezer" }, "performances" ],
      "get_tag" => [ { slug: "jamcharts", type: "track" }, "tracks" ],
      "list_songs" => [ {}, "songs" ],
      "list_venues" => [ {}, "venues" ],
      "list_playlists" => [ {}, "playlists" ]
    }.each do |tool, (arguments, key)|
      it "reports every match and pages through them in #{tool}" do
        all = data_from(tool, arguments)
        first = data_from(tool, { **arguments, limit: 2 })
        rest = data_from(tool, { **arguments, limit: 250, offset: 2 })

        expect(first).to include("total" => all[key].size, "offset" => 0, "has_more" => true)
        expect(rest).to include("total" => all[key].size, "offset" => 2, "has_more" => false)
        expect(first[key] + rest[key]).to eq(all[key])
      end
    end

    it "lists a track once when it has the same tag twice" do
      create(:track_tag, track: Track.first, tag: Tag.first, notes: "again")
      expect(data_from("get_tag", { slug: "jamcharts", type: "track" })["total"]).to eq(3)
    end
  end

  describe "times_played" do
    before do
      create_performance("1997-11-22")
      create(:track, show: Show.first, position: 2, set: "S", songs: [ song ])
    end

    it "agrees across tools" do
      counts = [
        data_from("get_song", { slug: "tweezer" })["times_played"],
        data_from("list_songs").dig("songs", 0, "times_played"),
        data_from("search", { query: "tweezer" }).dig("songs", 0, "times_played"),
        data_from("stats", { stat_type: "song_frequency" }).dig("songs", 0, "times_played")
      ]
      expect(counts).to eq([ 1, 1, 1, 1 ])
    end

    it "is used by the list_songs min_plays filter" do
      expect(data_from("list_songs", { min_plays: 2 })["songs"]).to eq([])
    end
  end

  describe "get_song filters" do
    let(:other_venue) { create(:venue, name: "Red Rocks") }
    let(:other_tour) { create(:tour, name: "Summer Tour 1998", starts_on: "1998-06-01", ends_on: "1998-08-31") }

    before do
      create_performance("1997-11-22")
      tagged = create_performance("1998-07-01", venue: other_venue, tour: other_tour)
      create(:track_tag, track: tagged, tag: create(:tag, name: "Jamcharts"))
    end

    {
      year: 1998,
      venue_slug: "red-rocks",
      tour_slug: "summer-tour-1998",
      tag_slug: "jamcharts"
    }.each do |filter, value|
      it "limits performances by #{filter}" do
        result = data_from("get_song", { slug: "tweezer", filter => value })
        expect(result["performances"].pluck("date")).to eq([ "1998-07-01" ])
        expect(result).to include("total" => 1, "times_played" => 2)
      end
    end

    it "rejects an unknown tag" do
      expect(error_from("get_song", { slug: "tweezer", tag_slug: "jamchart" })).to include("Tag not found", "jamcharts")
    end
  end

  describe "get_tour" do
    it "includes the tour's shows" do
      create_performance("1997-11-22")
      expect(data_from("get_tour", { slug: "fall-tour-1997" })["shows"]).to contain_exactly(
        a_hash_including("date" => "1997-11-22", "venue" => "Hampton Coliseum")
      )
    end
  end

  describe "get_show dates" do
    before { create_performance("1999-12-31") }

    [ "1999-12-31", "12/31/99", "NYE 1999", "December 31, 1999" ].each do |date|
      it "accepts #{date}" do
        expect(data_from("get_show", { date: })["date"]).to eq("1999-12-31")
      end
    end

    it "explains an unreadable date" do
      expect(error_from("get_show", { date: "garbage" })).to include("garbage", "YYYY-MM-DD")
    end

    it "names the nearest shows when there was none that day" do
      create_performance("2000-05-15")
      expect(error_from("get_show", { date: "2000-01-15" })).to include("Show not found", "1999-12-31", "2000-05-15")
    end
  end

  describe "helpful errors" do
    before { create_performance("1997-11-22") }

    it "suggests a close slug" do
      expect(error_from("get_song", { slug: "twezer" })).to include("Did you mean: tweezer")
    end

    it "suggests slugs containing the term" do
      expect(error_from("get_venue", { slug: "hampton" })).to include("hampton-coliseum")
    end

    it "never suggests unpublished playlists" do
      create(:playlist, name: "Secret Jams", slug: "secret-jams", published: false)
      expect(error_from("get_playlist", { slug: "secret-jam" })).not_to include("secret-jams")
    end

    it "names an unknown parameter" do
      expect(error_from("list_shows", { bogus: 1 })).to include("bogus")
    end

    it "rejects a negative limit" do
      expect(error_from("get_song", { slug: "tweezer", limit: -1 })).to include("limit")
    end

    it "explains a malformed range date" do
      expect(error_from("list_shows", { start_date: "garbage" })).to include("start_date", "YYYY-MM-DD")
    end

    it "suggests a tour slug in list_shows" do
      expect(error_from("list_shows", { tour_slug: "fall-1997" })).to include("Tour not found", "fall-tour-1997")
    end

    {
      "get_show" => "date", "get_song" => "slug", "get_audio_track" => "slug",
      "get_tour" => "slug", "get_venue" => "slug", "get_playlist" => "slug"
    }.each do |tool, param|
      it "asks for #{param} or random in #{tool}" do
        expect(error_from(tool)).to include(param, "random")
      end
    end

    it "returns a random playlist on request" do
      create(:playlist, name: "Best Jams", slug: "best-jams")
      expect(data_from("get_playlist", { random: true })["slug"]).to eq("best-jams")
    end
  end

  describe "states" do
    before { create_performance("1997-11-22") }

    it "accepts a full state name in stats" do
      result = data_from("stats", { stat_type: "song_frequency", state: "Virginia" })
      expect(result["songs"].pluck("song")).to eq([ "Tweezer" ])
    end

    it "accepts a full state name in list_venues" do
      create(:venue, state: "WV")
      expect(data_from("list_venues", { state: "virginia" })["venues"].pluck("name")).to eq([ "Hampton Coliseum" ])
    end

    it "rejects a state without shows" do
      expect(error_from("stats", { stat_type: "geographic", geo_type: "never_played", state: "Narnia" })).to include("Narnia")
    end
  end

  describe "stats parameters" do
    before { create_performance("1997-11-22") }

    it "rejects a parameter the stat_type would ignore" do
      expect(error_from("stats", { stat_type: "transitions", song_slug: "tweezer", year: 1997 })).to include("year", "transitions")
    end

    it "suggests a close song slug" do
      expect(error_from("stats", { stat_type: "transitions", song_slug: "twezer" })).to include("tweezer")
    end

    it "accepts a year_range in either order" do
      result = data_from("stats", { stat_type: "song_frequency", year_range: [ 1999, 1995 ] })
      expect(result["songs"].size).to eq(1)
    end

    it "requires a state for state_debuts" do
      expect(error_from("stats", { stat_type: "geographic", geo_type: "state_debuts" })).to include("state")
    end
  end

  describe "call records" do
    before { create_performance("1997-11-22") }

    def last_call
      McpCall.last.slice(:client, :tool, :outcome, :error_type).symbolize_keys
    end

    it "records successful calls" do
      call_tool("get_song", { slug: "tweezer" }, client: "anthropic")
      expect(last_call).to eq(client: "anthropic", tool: "get_song", outcome: "ok", error_type: "")
    end

    it "records how long the call took" do
      call_tool("get_song", { slug: "tweezer" })
      expect(McpCall.last.duration_ms).to be >= 0
    end

    it "records failed calls by type" do
      call_tool("get_song", { slug: "twezer" })
      expect(last_call).to include(tool: "get_song", outcome: "error", error_type: "not_found")
    end

    it "records stats parameters that do not apply" do
      call_tool("stats", { stat_type: "transitions", song_slug: "tweezer", state: "VA" })
      expect(last_call).to include(tool: "stats", outcome: "error", error_type: "unsupported_parameter")
    end

    it "records arguments rejected by the schema" do
      call_tool("list_shows", { bogus: 1 })
      expect(last_call).to include(tool: "list_shows", outcome: "error", error_type: "invalid_arguments")
    end

    it "records empty results" do
      call_tool("search", { query: "zzzzzz" })
      expect(last_call).to include(tool: "search", outcome: "empty")
    end

    it "does not call a found venue empty when it has no other names" do
      call_tool("get_venue", { slug: "hampton-coliseum" })
      expect(last_call).to include(tool: "get_venue", outcome: "ok")
    end

    it "records filters that leave a song without performances as empty" do
      call_tool("get_song", { slug: "tweezer", year: 2024 })
      expect(last_call).to include(tool: "get_song", outcome: "empty")
    end

    it "reports unexpected exceptions" do
      allow(Sentry).to receive(:capture_exception)
      allow(SearchService).to receive(:call).and_raise("boom")
      post_rpc("tools/call", { name: "search", arguments: { query: "tweezer" } })
      expect(Sentry).to have_received(:capture_exception).with(an_object_having_attributes(message: "boom"))
      expect(last_call).to include(tool: "search", outcome: "exception", error_type: "RuntimeError")
    end

    it "does not record the name of a tool that does not exist" do
      post_rpc("tools/call", { name: "private words", arguments: {} })
      expect(last_call).to include(tool: "unknown", outcome: "exception")
    end

    it "ignores requests that are not tool calls" do
      expect { post_rpc("tools/list", {}) }.not_to change(McpCall, :count)
    end

    it "still answers when the record cannot be saved" do
      allow(McpCall).to receive(:create!).and_raise(ActiveRecord::ConnectionNotEstablished)
      allow(Sentry).to receive(:capture_exception)
      post_rpc("tools/call", { name: "get_song", arguments: { slug: "tweezer" } })
      expect(JSON.parse(response.body).dig("result", "isError")).to be(false)
      expect(Sentry).to have_received(:capture_exception)
    end

    it "keeps what the caller typed out of the logs" do
      output = StringIO.new
      logger = ActiveSupport::Logger.new(output)
      allow(Rails).to receive(:logger).and_return(logger)
      call_tool("search", { query: "private words" })
      call_tool("get_song", { slug: "private-words" })
      expect(output.string).to include("tool=get_song outcome=error error_type=not_found")
      expect(output.string).not_to match(/private.words/)
      expect(request.filtered_parameters.to_s).not_to match(/private.words/)
    end
  end
end
