require "rails_helper"

RSpec.describe "Reset password page" do
  it "does not load analytics, which would report the reset token" do
    get "/reset-password/secrettoken"
    expect(response.body).not_to include("googletagmanager")
  end

  it "loads analytics on other pages" do
    get "/"
    expect(response.body).to include("googletagmanager")
  end
end
