class McpCall < ApplicationRecord
  CLIENTS = %w[default openai anthropic].freeze
  OUTCOMES = %w[ok empty error exception].freeze

  validates :tool, :duration_ms, presence: true
  validates :client, inclusion: { in: CLIENTS }
  validates :outcome, inclusion: { in: OUTCOMES }
end
