class RelistenNotifier
  URL = "https://api.relisten.net/api/v2/import/phishin".freeze
  CONNECT_TIMEOUT_S = 5
  TIMEOUT_S = 30

  class Error < StandardError; end

  def self.configured?
    api_key.present?
  end

  def self.call
    response = Typhoeus.post(
      URL,
      headers: { "X-Relisten-Api-Key" => api_key },
      connecttimeout: CONNECT_TIMEOUT_S,
      timeout: TIMEOUT_S
    )
    return if response.success?
    raise Error, response.code.to_i.zero? ? response.return_message : "HTTP #{response.code}"
  end

  def self.api_key
    ENV.fetch("RELISTEN_API_KEY", nil)
  end
  private_class_method :api_key
end
