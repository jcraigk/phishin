require "rails_helper"

RSpec.describe "Admin adding a Banter tag", :js do
  let(:show) { create(:show, date: "2025-08-01", published: false) }
  let!(:track) { create(:track, show:, position: 1, title: "Loving Cup") }

  before do
    create(:tag, name: "Banter")
    create(:tag, name: "Tease")
    sign_in_via_jwt(create(:user, :admin))
    visit "/admin/shows/2025-08-01"
    click_on "Add tags to this track"
  end

  def choose(tag) = find(".admin-tag-add select").select(tag)
  def add_tag = find(".admin-tag-add").click_on("Add")

  def fill_in_banter
    choose "Banter"
    fill_in "Notes", with: "Trey thanks the crowd"
    fill_in "Transcript", with: "TREY: Thanks so much everybody"
  end

  it "saves the transcript along with the notes" do
    fill_in_banter
    add_tag
    expect(page).to have_css(".admin-tag-row .admin-tag-name", text: "Banter")
    expect(track.track_tags.sole).to have_attributes(
      notes: "Trey thanks the crowd", transcript: "TREY: Thanks so much everybody"
    )
  end

  it "offers the transcript only for Banter" do
    expect(page).to have_no_field("Transcript")
    choose "Banter"
    expect(page).to have_field("Transcript")
    choose "Tease"
    expect(page).to have_no_field("Transcript")
  end

  it "does not save a transcript typed before switching to another tag" do
    fill_in_banter
    choose "Tease"
    add_tag
    expect(page).to have_css(".admin-tag-row .admin-tag-name", text: "Tease")
    expect(track.track_tags.sole.transcript).to be_blank
  end
end
