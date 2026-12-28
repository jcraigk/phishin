require "rails_helper"

RSpec.describe "Expired session", :js do
  let(:user) { create(:user) }

  it "logs the visitor out when their token has been revoked" do
    sign_in_via_jwt(user)
    user.change_password("newpassword")

    visit "/"

    expect(page).to have_text("Your session has expired")
    expect(page.evaluate_script("localStorage.getItem('jwt')")).to be_nil
  end

  it "keeps the visitor logged in while their token is valid" do
    sign_in_via_jwt(user)

    visit "/"

    expect(page).to have_text(user.username)
    expect(page.evaluate_script("localStorage.getItem('jwt')")).to be_present
  end
end
