FactoryBot.define do
  factory :mcp_call do
    client { "anthropic" }
    tool { "get_show" }
    outcome { "ok" }
    duration_ms { 20 }
  end
end
