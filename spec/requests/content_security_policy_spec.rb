require "rails_helper"

RSpec.describe "Content security policy" do
  let(:policy) { response.headers["Content-Security-Policy"].to_s }
  let(:script_src) { policy[/script-src [^;]+/].to_s }

  it "only allows inline scripts that carry the request nonce" do
    get "/"

    nonce = script_src[/'nonce-([^']+)'/, 1]
    executable = Nokogiri::HTML(response.body).css("script:not([src])").reject { it["type"].to_s.include?("json") }

    expect(nonce).to be_present
    expect(script_src).not_to include("unsafe-inline")
    expect(executable).not_to be_empty
    expect(executable.pluck("nonce")).to all(eq(nonce))
  end

  it "uses a fresh nonce for every request" do
    nonces = Array.new(2) do
      get "/"
      response.headers["Content-Security-Policy"].to_s[/'nonce-([^']+)'/, 1]
    end

    expect(nonces.uniq.size).to eq(2)
  end

  it "allows google profile pictures" do
    get "/"
    expect(policy[/img-src [^;]+/]).to include("https://*.googleusercontent.com")
  end

  it "blocks plugins and foreign base urls" do
    get "/"
    expect(policy).to include("object-src 'none'", "base-uri 'self'")
  end
end
