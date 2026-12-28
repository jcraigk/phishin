require "rails_helper"

describe "Search suggestions", :js do
  let(:venue) { create(:venue, name: "Tweeter Center", city: "Camden", state: "NJ", shows_with_audio_count: 1) }

  before do
    show = create(:show, date: "1995-12-31", venue:)
    { "Tweezer" => 9, "Tweezer Reprise" => 5 }.each_with_index do |(title, tracks_with_audio_count), index|
      create(:track, show:, title:, position: index + 1, songs: [ create(:song, title:, tracks_with_audio_count:) ])
    end
  end

  def nav_search
    find_by_id("nav-search")
  end

  def suggestion(text)
    find(".search-suggestion", text:)
  end

  it "opens the page of a clicked suggestion" do
    visit "/faq"
    nav_search.send_keys("twee")
    expect(page).to have_css(".search-suggestion", count: 4)
    suggestion("Tweeter Center").click
    expect(page).to have_current_path("/venues/tweeter-center")
    expect(page).to have_no_css(".search-suggestion")
  end

  it "opens the page of a suggestion picked with the keyboard" do
    visit "/faq"
    nav_search.send_keys("tweez")
    expect(page).to have_css(".search-suggestion", text: "Tweezer Reprise")
    nav_search.send_keys(:down, :down, :enter)
    expect(page).to have_current_path("/songs/tweezer-reprise")
  end

  it "runs a normal search when nothing is highlighted" do
    visit "/faq"
    nav_search.send_keys("tweez")
    expect(page).to have_css(".search-suggestion", text: "Tweezer Reprise")
    nav_search.send_keys(:enter)
    expect(page).to have_current_path("/search?term=tweez")
    expect(page).to have_no_css(".search-suggestion")
  end

  it "closes on escape and keeps the typed term" do
    visit "/faq"
    nav_search.send_keys("tweez")
    expect(page).to have_css(".search-suggestion", text: "Tweezer Reprise")
    nav_search.send_keys(:escape)
    expect(page).to have_no_css(".search-suggestion")
    expect(nav_search.value).to eq("tweez")
  end

  it "suggests shows by date" do
    visit "/faq"
    nav_search.send_keys("12/31/95")
    suggestion("Dec 31, 1995").click
    expect(page).to have_current_path("/1995-12-31")
  end

  it "suggests only songs on the songs page" do
    visit "/songs"
    find_by_id("search").send_keys("twee")
    expect(page).to have_css(".search-suggestion", text: "Tweezer Reprise")
    expect(page).to have_no_css(".search-suggestion", text: "Tweeter Center")
  end

  it "shows matching tags in search results when no venue matches" do
    create(:tag, name: "Jamcharts")
    visit "/search?term=jamcharts"
    expect(page).to have_css("h2", text: "Tags")
  end

  it "requests each search only once" do
    visit "/search?term=tweezer"
    expect(page).to have_css("h2", text: "Songs")
    requests = page.evaluate_script("performance.getEntriesByType('resource').filter((e) => e.name.includes('/api/v2/search/')).length")
    expect(requests).to eq(1)
  end

  it "searches again when only the scope changes" do
    visit "/search?term=twee"
    expect(page).to have_css("h2", text: "Venues")
    select "Songs", from: "search-scope"
    click_on "Search"
    expect(page).to have_no_css("h2", text: "Venues")
    expect(page).to have_css("h2", text: "Songs")
  end
end
