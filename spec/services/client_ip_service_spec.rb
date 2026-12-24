require "rails_helper"

RSpec.describe ClientIpService do
  def client_ip(headers)
    described_class.call(Rack::MockRequest.env_for("/", headers))
  end

  it "trusts the cloudflare header on requests from cloudflare" do
    expect(client_ip("HTTP_CF_CONNECTING_IP" => "198.51.100.9", "REMOTE_ADDR" => "172.68.1.1")).to eq("198.51.100.9")
  end

  it "trusts the cloudflare header on ipv6 requests from cloudflare" do
    expect(client_ip("HTTP_CF_CONNECTING_IP" => "198.51.100.9", "REMOTE_ADDR" => "2606:4700::1")).to eq("198.51.100.9")
  end

  it "ignores the cloudflare header from anywhere else" do
    expect(client_ip("HTTP_CF_CONNECTING_IP" => "198.51.100.9", "REMOTE_ADDR" => "203.0.113.5")).to eq("203.0.113.5")
  end

  it "falls back to the peer when cloudflare sends no header" do
    expect(client_ip("REMOTE_ADDR" => "172.68.1.1")).to eq("172.68.1.1")
  end
end
