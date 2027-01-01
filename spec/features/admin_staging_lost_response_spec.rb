require "rails_helper"

RSpec.describe "Admin staging when a response is lost", :js do
  let(:show) { create(:show, date: "2025-08-01", published: false, audio_status: "missing") }

  before do
    create(:staged_source, show:, position: 1, offset_s: 0, duration_s: 1500)
    15.times do |i|
      create(:staged_track, show:, position: i + 1, title: "Song #{i + 1}", start_s: i * 100, end_s: (i + 1) * 100)
    end
    sign_in_via_jwt(create(:user, :admin))
    visit "/admin/shows/2025-08-01"
    all("li.admin-staging-track .admin-audio-position").last.click
  end

  def break_fetch(before_failing)
    page.execute_script(<<~JS)
      const realFetch = window.fetch;
      window.fetch = async (url, options = {}) => {
        if (options.method !== "DELETE") return realFetch(url, options);
        #{before_failing}
        throw new TypeError("Failed to fetch");
      };
    JS
  end

  def remove_track = accept_confirm { find("li.is-selected button[aria-label='Remove track']").click }

  def in_view?(element)
    page.evaluate_script("(({ top, bottom }) => top >= 0 && bottom <= innerHeight)(arguments[0].getBoundingClientRect())", element)
  end

  it "drops a track the server did delete" do
    break_fetch("await realFetch(url, options);")
    remove_track
    expect(page).to have_css("li.admin-staging-track", count: 14)
  end

  it "keeps the track and shows the error on screen when the delete never arrived" do
    break_fetch("")
    remove_track
    expect(in_view?(find(".admin-error", text: "Failed to fetch"))).to be(true)
    expect(page).to have_css("li.admin-staging-track", count: 15)
  end
end
