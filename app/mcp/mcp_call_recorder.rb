class McpCallRecorder
  UNKNOWN_TOOL = "unknown"

  def self.around_request(client)
    ->(data, &block) { new(client, data).record(&block) }
  end

  def self.report_exception(exception, _context = nil)
    return if exception.is_a?(MCP::Server::RequestHandlerError)
    Sentry.capture_exception(exception)
  end

  def initialize(client, data)
    @client = client
    @data = data
  end

  def record
    started_at = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    result = yield
    save(outcome_of(result), error_type_of(result), started_at) if tool_call?
    result
  rescue StandardError => e
    save("exception", (e.try(:original_error) || e).class.name, started_at) if tool_call?
    raise
  end

  private

  attr_reader :client, :data

  def tool_call?
    data[:method] == "tools/call"
  end

  def tool
    ToolBuilder.tool_names.include?(data[:tool_name]) ? data[:tool_name] : UNKNOWN_TOOL
  end

  def outcome_of(result)
    return "error" if result[:isError]
    empty?(result[:structuredContent].to_h) ? "empty" : "ok"
  end

  def empty?(content)
    total = content[:total] || content[:total_results]
    return total.zero? if total

    lists = content.values.grep(Array)
    !content.key?(:slug) && lists.any? && lists.all?(&:empty?)
  end

  def error_type_of(result)
    return "" unless result[:isError]
    result.dig(:_meta, :error_type) || "invalid_arguments"
  end

  def save(outcome, error_type, started_at)
    duration_ms = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at) * 1000).round
    line = "[MCP] client=#{client} tool=#{tool} outcome=#{outcome} error_type=#{error_type} duration_ms=#{duration_ms}"
    Rails.logger.public_send(outcome == "ok" ? :info : :warn, line)
    McpCall.create!(client:, tool:, outcome:, error_type:, duration_ms:)
  rescue ActiveRecord::ActiveRecordError => e
    Sentry.capture_exception(e)
  end
end
