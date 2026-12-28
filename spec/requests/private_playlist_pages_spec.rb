require "rails_helper"

RSpec.describe "Private playlist pages" do
  before { create(:playlist, name: "Secret Jams", slug: "secret-jams", published: false) }

  it "gives crawlers a 404 that does not name the playlist" do
    get "/play/secret-jams"
    expect(response).to have_http_status(:not_found)
    expect(response.body).not_to include("Secret Jams")
  end

  it "keeps the playlist out of the markdown view" do
    get "/play/secret-jams", headers: { "Accept" => "text/markdown" }
    expect(response.body).not_to include("Secret Jams")
  end
end
