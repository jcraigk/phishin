class McpCallLogger
  MAX_ARGUMENTS_LENGTH = 500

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
    log(outcome_of(result), started_at, error_text(result)) if tool_call?
    result
  rescue StandardError => e
    log("exception", started_at, (e.try(:original_error) || e).message) if tool_call?
    raise
  end

  private

  attr_reader :client, :data

  def tool_call?
    data[:method] == "tools/call"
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

  def error_text(result)
    result.dig(:content, 0, :text) if result[:isError]
  end

  def log(outcome, started_at, message)
    duration = ((Process.clock_gettime(Process::CLOCK_MONOTONIC) - started_at) * 1000).round
    arguments = data[:tool_arguments].to_json.truncate(MAX_ARGUMENTS_LENGTH)
    line = "[MCP] client=#{client} tool=#{data[:tool_name]} outcome=#{outcome} duration_ms=#{duration} args=#{arguments}"
    line += " message=#{message.squish.to_json}" if message
    Rails.logger.public_send(outcome == "ok" ? :info : :warn, line)
  end
end
