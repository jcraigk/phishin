require "rails_helper"

RSpec.describe "Notes containing markup", :js do
  let(:payload) { "Source: AKG 460\n<img src=x onerror=\"window.pwned = true\"> taper@example.com" }
  let(:show) { create(:show, date: "2023-08-01", taper_notes: payload) }

  it "shows taper notes as plain text" do
    create(:track, show:)

    visit "/2023-08-01/taper-notes"

    within(".modal-content .taper-notes") do
      expect(page).to have_text("<img src=x")
      expect(page).to have_no_css("img")
    end
    expect(page.evaluate_script("window.pwned")).to be_nil
  end

  it "shows tag transcripts as plain text" do
    tag = create(:tag, name: "Banter", description: "Banter")
    create(:track_tag, track: create(:track, show:), tag:, transcript: payload)

    visit "/2023-08-01"
    find(".leftside-tertiary .tag-badge", text: "Banter").click

    within(".modal-content .transcript-quote") do
      expect(page).to have_text("<img src=x")
      expect(page).to have_no_css("img")
    end
  end
end
