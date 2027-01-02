require "rails_helper"

RSpec.describe "API v2 Years" do
  describe "GET /years" do
    let(:venue1) { create(:venue) }
    let(:venue2) { create(:venue) }
      let!(:show1) { create(:show, date: "1987-05-01", venue: venue1) }
  let!(:show2) { create(:show, date: "1986-07-15", venue: venue1) }
  let!(:show3) { create(:show, date: "2003-12-01", venue: venue2) }

    it "returns a list of years with show counts, venue counts, and eras" do
      get_api "/years"

      expect(response).to have_http_status(:ok)

      json = JSON.parse(response.body)

      # Test the first year in the response (1983-1987)
      first_period = json.find { |period| period["period"] == "1983-1987" }
      expect(first_period).to include(
        "period" => "1983-1987",
        "shows_count" => 2,
        "shows_duration" => show1.duration + show2.duration,
        "venues_count" => 1,
        "era" => "1.0"
      )

      # Test a year from a different era (2003)
      year_2003 = json.find { |period| period["period"] == "2003" }
      expect(year_2003).to include(
        "period" => "2003",
        "shows_count" => 1,
        "shows_duration" => show3.duration,
        "venues_count" => 1,
        "era" => "2.0"
      )
    end

    it "excludes periods that have no shows" do
      get_api "/years"

      json = JSON.parse(response.body)

      expect(json.map { |period| period["period"] }).to contain_exactly("1983-1987", "2003")
    end

    context "when a year has no chosen cover show" do
      let!(:unpublished) { create(:show, date: "2003-01-01", published: false) }
      let!(:later) { create(:show, date: "2003-12-02") }
      let!(:latest) { create(:show, date: "2003-12-03") }

      def attach_art(show)
        show.cover_art.attach(io: Rails.public_path.join("placeholders/cover-art-small.jpg").open, filename: "art.jpg", content_type: "image/jpeg")
      end

      def cover_for(period)
        get_api "/years"
        JSON.parse(response.body).find { it["period"] == period }["cover_art_urls"]
      end

      it "uses its first published show that has art" do
        [ unpublished, later, latest ].each { attach_art(it) }
        expect(cover_for("2003")).to eq(later.reload.cover_art_urls.stringify_keys)
      end

      it "has no cover when none of its shows have art" do
        expect(cover_for("2003")).to be_nil
      end

      it "prefers the chosen show" do
        chosen = create(:show, date: ApiV2::Years::COVER_ART["2003"])
        earlier = create(:show, date: "2003-02-14")
        [ chosen, earlier ].each { attach_art(it) }
        expect(cover_for("2003")).to eq(chosen.reload.cover_art_urls.stringify_keys)
      end
    end
  end
end
