require "rails_helper"

RSpec.describe "API v2 Search Suggestions" do
  include ApiHelper

  let(:json) { JSON.parse(response.body, symbolize_names: true) }

  before do
    create(:song, title: "Tweezer")
    create(:venue, name: "Tweeter Center", city: "Camden", state: "NJ")
  end

  it "returns suggestions for the term" do
    get_api("/search_suggestions", params: { term: "tweez" })
    expect(json).to eq(suggestions: [ { type: "song", title: "Tweezer", detail: nil, path: "/songs/tweezer" } ])
  end

  it "limits suggestions to the scope" do
    get_api("/search_suggestions", params: { term: "twee", scope: "venues" })
    expect(json[:suggestions].pluck(:title)).to eq([ "Tweeter Center" ])
  end

  it "returns an empty list for a one-character term" do
    get_api("/search_suggestions", params: { term: "t" })
    expect(json).to eq(suggestions: [])
  end

  it "requires a term" do
    get_api("/search_suggestions")
    expect(response).to have_http_status(:bad_request)
  end

  it "rejects an unknown scope" do
    get_api("/search_suggestions", params: { term: "twee", scope: "nope" })
    expect(response).to have_http_status(:bad_request)
  end
end
