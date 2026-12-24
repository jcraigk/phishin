class UserFromJwtService < ApplicationService
  param :token

  def call
    return if token.blank?
    user = User.find_by(id: payload["sub"])
    user if user&.token_version == payload.fetch("ver", 0)
  rescue JWT::DecodeError
    nil
  end

  private

  def payload
    @payload ||= JWT.decode(token, Rails.application.secret_key_base, true, algorithm: "HS256").first
  end
end
