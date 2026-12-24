require "rails_helper"

RSpec.describe "Admin MCP usage", :js do
  before do
    create_list(:mcp_call, 3, tool: "search")
    create(:mcp_call, client: "openai", tool: "stats", outcome: "error", error_type: "unsupported_parameter")
    sign_in_via_jwt(create(:user, :admin))
  end

  it "shows calls by tool and the top errors on the traffic page" do
    visit "/admin/traffic"

    within(".admin-mcp-usage") do
      expect(page).to have_css("h2", text: /MCP Tool Calls\s+4/)
      expect(page).to have_css("tr", text: /search 3 0 0 20 ms/)
      expect(page).to have_css("tr", text: /stats: unsupported parameter 1/)
    end
  end

  it "hides MCP calls when the page is narrowed to API traffic" do
    visit "/admin/traffic?client=api"

    expect(page).to have_css("h2", text: "API Traffic")
    expect(page).to have_no_css(".admin-mcp-usage")
  end
end
