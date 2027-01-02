require "rails_helper"

RSpec.describe "Admin staging fade start button", :js do
  let(:show) { create(:show, date: "2025-08-01", published: false, audio_status: "missing") }
  let(:fade_out_s) { 6 }
  let(:button) { "button[aria-label='Start the fade out at the playhead']" }
  let!(:closer) do
    create(:staged_source, show:, position: 1, offset_s: 0, duration_s: 200)
    create(:staged_track, show:, position: 1, title: "Opener", start_s: 0, end_s: 100, fade_out_s: 0)
    create(:staged_track, show:, position: 2, title: "Closer", start_s: 100, end_s: 200, fade_in_s: 0, fade_out_s:)
  end

  before do
    sign_in_via_jwt(create(:user, :admin))
    visit "/admin/shows/2025-08-01"
  end

  def select_track(position)
    find("li.admin-staging-track .admin-audio-position", text: position, exact_text: true).click
  end

  def move_playhead_to_center
    page.driver.browser.action.move_to(find("li.is-selected .waveform-scrubber").native).click.perform
    find("li.is-selected .admin-audio-status", text: /\A1[2-7]\d\.\ds\z/).text.to_f
  end

  def saved = closer.reload.slice(:end_s, :fade_out_s).transform_values(&:to_f)

  def click_fade_start
    select_track(2)
    at = move_playhead_to_center
    find("li.is-selected #{button}").click
    expect(page).to have_field("End", with: (at + 6).round(1).to_s.delete_suffix(".0"))
    (at + 6).round(1)
  end

  it "ends the track one fade length after the playhead" do
    fade_end = click_fade_start
    expect(saved).to eq("end_s" => fade_end, "fade_out_s" => 6.0)
  end

  it "is not offered where a track runs into the next one" do
    select_track(1)
    expect(page).to have_css("li.is-selected button[aria-label='Move the seam to the playhead']")
    expect(page).to have_no_css(button)
  end

  context "when the fade is switched off" do
    let(:fade_out_s) { 0 }

    it "switches a 6 second fade on" do
      fade_end = click_fade_start
      expect(saved).to eq("end_s" => fade_end, "fade_out_s" => 6.0)
    end
  end

  context "when less audio is left than the fade needs" do
    let(:fade_out_s) { 90 }

    it "is disabled and says why" do
      select_track(2)
      move_playhead_to_center
      expect(find("li.is-selected #{button}", visible: :all)[:title]).to include("Less than 90s of audio")
      expect(page).to have_css("li.is-selected #{button}[disabled]")
    end
  end
end
