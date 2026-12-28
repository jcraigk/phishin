require "rails_helper"

RSpec.describe "API v2 Admin MCP Usage" do
  let(:admin) { create(:user, :admin) }
  let(:admin_headers) { { "X-Auth-Token" => UserJwtService.call(admin) } }

  before { travel_to(Time.zone.local(2026, 12, 24, 14, 30)) }

  def usage(window)
    get "/api/v2/admin/traffic/mcp?window=#{window}", headers: admin_headers
    JSON.parse(response.body)
  end

  it "requires admin" do
    get "/api/v2/admin/traffic/mcp"
    expect(response).to have_http_status(:unauthorized)
  end

  it "totals calls by outcome and client" do
    create_list(:mcp_call, 2)
    create(:mcp_call, client: "openai", outcome: "empty")
    create(:mcp_call, client: "default", outcome: "error", error_type: "not_found")
    create(:mcp_call, client: "default", outcome: "exception", error_type: "RuntimeError")

    expect(usage("7d")).to include(
      "window" => "7d",
      "total" => 5,
      "outcomes" => { "ok" => 2, "empty" => 1, "error" => 1, "exception" => 1 },
      "clients" => { "default" => 2, "openai" => 1, "anthropic" => 2 }
    )
  end

  it "breaks calls down by tool, most used first" do
    create(:mcp_call, tool: "stats", outcome: "error", error_type: "unsupported_parameter", duration_ms: 5)
    create(:mcp_call, tool: "search", outcome: "empty", duration_ms: 10)
    create(:mcp_call, tool: "search", duration_ms: 31)

    expect(usage("7d")["tools"]).to eq([
      { "tool" => "search", "count" => 2, "empty" => 1, "failed" => 0, "average_ms" => 21 },
      { "tool" => "stats", "count" => 1, "empty" => 0, "failed" => 1, "average_ms" => 5 }
    ])
  end

  it "lists the most common errors" do
    create(:mcp_call, tool: "get_song", outcome: "error", error_type: "not_found")
    create_list(:mcp_call, 2, tool: "stats", outcome: "error", error_type: "unsupported_parameter")

    expect(usage("7d")["errors"]).to eq([
      { "tool" => "stats", "error_type" => "unsupported_parameter", "count" => 2 },
      { "tool" => "get_song", "error_type" => "not_found", "count" => 1 }
    ])
  end

  it "leaves out calls before the window" do
    create(:mcp_call, created_at: 8.days.ago)
    create(:mcp_call)
    expect(usage("7d")["total"]).to eq(1)
  end

  it "answers with zeros when nothing was recorded" do
    expect(usage("24h")).to include("total" => 0, "tools" => [], "errors" => [])
  end

  it "rejects unsupported windows" do
    usage("3d")
    expect(response).to have_http_status(:bad_request)
  end
end
