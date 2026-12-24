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
      let(:profile) do
        { id: "123", email: "fan@example.com", verified_email: true, picture: avatar_url }
      end

      before do
        allow(Typhoeus).to receive_messages(
          post: instance_double(Typhoeus::Response, body: { access_token: "token" }.to_json),
          get: instance_double(Typhoeus::Response, body: profile.to_json)
        )
        get "/oauth/google"
        get "/oauth/callback/google", params: { state: session[:oauth_state], code: "code" }
      end

      it "logs the user in" do
        expect(session[:email]).to eq("fan@example.com")
      end

      it "hands the avatar URL to the session" do
        expect(session[:avatar_url]).to eq(avatar_url)
      end

      it "passes the avatar URL to the app once" do
        follow_redirect!
        expect(response.body).to include(avatar_url)
        expect(session[:avatar_url]).to be_nil
      end
    end
  end
end
