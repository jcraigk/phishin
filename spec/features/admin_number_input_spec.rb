require "rails_helper"

RSpec.describe "Admin number fields", :js do
  let(:show) { create(:show, date: "2025-08-01", published:, audio_status:) }

  def retype(field, text)
    field.send_keys(:end, *Array.new(field.value.length, :backspace))
    expect(field.value).to eq("")
    field.send_keys(text)
  end

  context "when trimming a track" do
    let(:published) { true }
    let(:audio_status) { "complete" }
    let(:fade_out) { find_field("Fade out") }

    before do
      create(:track, show:, title: "Slave", position: 1, duration: 600_000, audio_status: "complete")
      sign_in_via_jwt(create(:user, :admin))
      visit "/admin/shows/2025-08-01"
      find("button[aria-label='Track actions']").click
      click_on "Trim"
    end

    it "lets the fade out be emptied and retyped" do
      retype(fade_out, "4")
      expect(fade_out.value).to eq("4")
    end

    it "restores the last value when the fade out is left empty" do
      fade_out.send_keys(:end, :backspace, :tab)
      expect(page).to have_field("Fade out", with: "6")
    end
  end

  context "when staging a show" do
    let(:published) { false }
    let(:audio_status) { "missing" }
    let!(:closer) do
      create(:staged_source, show:, position: 1, offset_s: 0, duration_s: 200)
      create(:staged_track, show:, position: 1, title: "Closer", start_s: 0, end_s: 200, fade_out_s: 6)
    end

    before do
      sign_in_via_jwt(create(:user, :admin))
      visit "/admin/shows/2025-08-01"
      find("li.admin-staging-track .admin-audio-position", text: "1", exact_text: true).click
    end

    it "saves a retyped fade that starts with a zero" do
      field = find(:xpath, "//label[contains(., 'Fade out')]//input[@type='number']")
      retype(field, "0.5")
      field.send_keys(:tab)
      expect(page).to have_css("li.is-selected")
      Timeout.timeout(5) { sleep 0.1 until closer.reload.fade_out_s.to_f == 0.5 }
      expect(field.value).to eq("0.5")
    end
  end
end
