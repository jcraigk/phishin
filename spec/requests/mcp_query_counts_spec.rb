require "rails_helper"

RSpec.describe "MCP tool query counts" do
  include FullShowHelpers

  def queries_for(name, arguments, path)
    body = { jsonrpc: "2.0", method: "tools/call", params: { name:, arguments: }, id: 1 }.to_json
    count_queries { post path, params: body, headers: { "Content-Type" => "application/json" } }.tap do
      expect(response.parsed_body.dig("result", "isError")).to be(false)
    end
  end

  before do
    { "1994-12-31" => 1, "1995-12-31" => 1, "1996-12-31" => 4, "1997-12-31" => 1 }.each do |date, tracks_count|
      create_full_show(date, tracks_count:)
    end
  end

  %w[/mcp /mcp/openai].each do |path|
    describe "on #{path}" do
      it "get_show does not depend on how many tracks are in the show" do
        short, long = %w[1995-12-31 1996-12-31].map { |date| queries_for("get_show", { date: }, path) }
        expect(long).to eq(short)
      end

      it "get_audio_track does not depend on how many tracks are in the show" do
        short, long = %w[1995-12-31 1996-12-31].map do |date|
          track = Track.joins(:show).find_by!(position: 1, shows: { date: })
          queries_for("get_audio_track", { slug: "#{date}/#{track.slug}" }, path)
        end
        expect(long).to eq(short)
      end

      it "get_playlist does not depend on how many tracks are in the playlist" do
        create_playlist("short-playlist", Track.first(2))
        create_playlist("long-playlist", Track.order(:id))
        short, long = %w[short-playlist long-playlist].map { |slug| queries_for("get_playlist", { slug: }, path) }
        expect(long).to eq(short)
      end
    end
  end
end
