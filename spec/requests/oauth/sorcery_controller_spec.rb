require "rails_helper"

RSpec.describe "Oauth::SorceryController" do
  describe "GET /oauth/:provider" do
    it "returns 404 for unknown provider" do
      get "/oauth/unknown"
      expect(response).to have_http_status(:not_found)
    end
  end

  describe "GET /oauth/callback/:provider" do
    it "returns 404 for unknown provider" do
      get "/oauth/callback/unknown"
      expect(response).to have_http_status(:not_found)
    end

    context "when Google returns a verified profile" do
      let(:avatar_url) { "https://lh3.googleusercontent.com/a/photo=s96-c" }
      let(:email) { "fan@example.com" }
      let(:profile) { { id: "123", email:, verified_email: true, picture: avatar_url } }

      def log_in_with_google
        get "/oauth/google"
        get "/oauth/callback/google", params: { state: session[:oauth_state], code: "code" }
      end

      before do
        allow(Typhoeus).to receive_messages(
          post: instance_double(Typhoeus::Response, body: { access_token: "token" }.to_json),
          get: instance_double(Typhoeus::Response, body: profile.to_json)
        )
      end

      it "logs the user in" do
        log_in_with_google
        expect(session[:email]).to eq("fan@example.com")
      end

      it "hands the avatar URL to the session" do
        log_in_with_google
        expect(session[:avatar_url]).to eq(avatar_url)
      end

      it "passes the avatar URL to the app once" do
        log_in_with_google
        follow_redirect!
        expect(response.body).to include(avatar_url)
        expect(session[:avatar_url]).to be_nil
      end

      context "when an account with that email already has a password" do
        let(:user) { create(:user) }
        let(:email) { user.email }

        it "drops the unverified password the first time google is linked" do
          log_in_with_google
          expect(user.reload.valid_password?("password")).to be(false)
        end

        it "revokes tokens issued before google was linked" do
          headers = { "X-Auth-Token" => UserJwtService.call(user) }
          log_in_with_google
          get("/api/v2/auth/user", headers:)
          expect(response).to have_http_status(:unauthorized)
        end

        it "keeps a password set after google was linked" do
          log_in_with_google
          user.reload.change_password("newpassword")
          log_in_with_google
          expect(user.reload.valid_password?("newpassword")).to be(true)
        end
      end
    end
  end
end
