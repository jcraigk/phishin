require "rails_helper"

RSpec.describe "API v2 pagination limits" do
  let(:json) { JSON.parse(response.body, symbolize_names: true) }

  before { create_list(:song, 4) }

  it "caps per_page at the documented maximum" do
    stub_const("ApiV2::Helpers::SharedHelpers::MAX_PER_PAGE", 3)
    get_api("/songs", params: { per_page: 100 })
    expect(json[:songs].size).to eq(3)
    expect(json[:total_pages]).to eq(2)
  end

  it "treats values below the minimum as the minimum" do
    get_api("/songs", params: { page: 0, per_page: 0 })
    expect(json[:songs].size).to eq(1)
    expect(json[:current_page]).to eq(1)
  end
end
