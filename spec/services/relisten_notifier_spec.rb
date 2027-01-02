require "rails_helper"

RSpec.describe RelistenNotifier do
  let(:response) { Typhoeus::Response.new(code: 200, return_code: :ok, body: "queued") }

  def with_key(value)
    allow(ENV).to receive(:fetch).and_call_original
    allow(ENV).to receive(:fetch).with("RELISTEN_API_KEY", nil).and_return(value)
  end

  before do
    with_key("relisten-key")
    allow(Typhoeus).to receive(:post).and_return(response)
  end

  it "asks Relisten to import from phish.in with the API key in a header" do
    described_class.call
    expect(Typhoeus).to have_received(:post).once.with(
      "https://api.relisten.net/api/v2/import/phishin",
      hash_including(headers: { "X-Relisten-Api-Key" => "relisten-key" })
    )
  end

  it "is configured only when the key is set" do
    expect(described_class).to be_configured
    with_key("")
    expect(described_class).not_to be_configured
  end

  context "when Relisten refuses the request" do
    let(:response) { Typhoeus::Response.new(code: 401, body: "relisten-key is wrong") }

    it "raises with the status and not the key" do
      expect { described_class.call }.to raise_error(described_class::Error, "HTTP 401")
    end
  end

  context "when Relisten cannot be reached" do
    let(:response) { Typhoeus::Response.new(code: 0, return_code: :couldnt_connect) }

    it "raises with the reason" do
      expect { described_class.call }.to raise_error(described_class::Error, /connect/i)
    end
  end
end
