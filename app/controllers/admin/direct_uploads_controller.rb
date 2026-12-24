class Admin::DirectUploadsController < ActiveStorage::DirectUploadsController
  skip_forgery_protection
  before_action :require_admin!

  private

  def require_admin!
    user = UserFromJwtService.call(request.headers["X-Auth-Token"])
    return head :unauthorized if user.nil?
    head :forbidden unless user.admin?
  end
end
