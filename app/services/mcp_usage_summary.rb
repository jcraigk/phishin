class McpUsageSummary < ApplicationService
  TOP_ERRORS = 10

  option :window

  def call
    {
      window:,
      total: outcomes.values.sum,
      outcomes:,
      clients: McpCall::CLIENTS.index_with(0).merge(scope.group(:client).count),
      tools:,
      errors:
    }
  end

  private

  def scope
    @scope ||= McpCall.where(created_at: TrafficCount.window_start(window)..)
  end

  def outcomes
    @outcomes ||= McpCall::OUTCOMES.index_with(0).merge(scope.group(:outcome).count)
  end

  def tools
    counts = scope.group(:tool, :outcome).count
    durations = scope.group(:tool).average(:duration_ms)
    rows = durations.map do |tool, average|
      by_outcome = McpCall::OUTCOMES.index_with { |outcome| counts.fetch([ tool, outcome ], 0) }
      {
        tool:,
        count: by_outcome.values.sum,
        empty: by_outcome["empty"],
        failed: by_outcome["error"] + by_outcome["exception"],
        average_ms: average.round
      }
    end
    rows.sort_by { |row| [ -row[:count], row[:tool] ] }
  end

  def errors
    scope.where.not(error_type: "")
         .group(:tool, :error_type)
         .count
         .sort_by { |key, count| [ -count, key ] }
         .first(TOP_ERRORS)
         .map { |(tool, error_type), count| { tool:, error_type:, count: } }
  end
end
