module ApiV2::Helpers::RateLimitHelper
  extend Grape::API::Helpers

  def rate_limit_ip!(name, limit:, within:)
    rate_limit!("#{name}/ip/#{ClientIpService.call(env)}", limit:, within:)
  end

  def rate_limit_email!(name, limit:, within:)
    digest = Digest::SHA256.hexdigest(params[:email].strip.downcase)
    rate_limit!("#{name}/email/#{digest}", limit:, within:)
  end

  private

  def rate_limit!(key, limit:, within:)
    count = Rails.cache.increment("rate_limit/#{key}", 1, expires_in: within)
    return if count.nil? || count <= limit
    error!({ message: "Too many attempts. Please try again later." }, 429)
  end
end
