require "rails_helper"

RSpec.describe "Google Avatar", :js do
  let(:user) { create(:user) }
  let(:avatar_url) { "/static/missing.png" }

  before do
    sign_in_via_jwt(user)
    page.execute_script("localStorage.setItem('avatarUrl', arguments[0])", avatar_url)
    visit "/faq"
  end

  after { page.current_window.resize_to(1366, 768) }

  context "when the image loads" do
    let(:avatar_url) do
      "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7"
    end

    it "replaces the username and arrow and opens the dropdown" do
      expect(page).to have_css(".user-dropdown .dropdown-trigger img.user-avatar")
      expect(page).to have_no_css(".user-dropdown .username, .user-dropdown .dropdown-trigger .icon")
      find(".user-dropdown .user-avatar").click
      expect(page).to have_css(".user-dropdown .dropdown-menu", text: "My Shows")
    end

    it "replaces the burger on small screens and still opens the menu" do
      page.current_window.resize_to(500, 900)
      find(".navbar-burger img.user-avatar").click
      expect(page).to have_css("#navbar.is-active .user-dropdown", text: "ACCOUNT")
    end

    it "is forgotten on logout" do
      find(".user-dropdown .user-avatar").click
      click_on "Logout"
      expect(page).to have_css(".login-btn")
      expect(page.evaluate_script("localStorage.getItem('avatarUrl')")).to be_nil
    end
  end

  context "when the image fails to load" do
    it "falls back to the username" do
      expect(page).to have_css(".user-dropdown .dropdown-trigger", text: user.username)
      expect(page).to have_no_css("img.user-avatar", visible: :all)
    end
  end
end
