Rails.application.configure do
  app_hosts = [ App.base_url, App.content_base_url ].uniq
  mapbox = %w[https://api.mapbox.com https://events.mapbox.com https://*.tiles.mapbox.com]
  analytics = %w[https://*.googletagmanager.com https://*.google-analytics.com https://*.analytics.google.com]
  dev_server = Rails.env.development? ? %w[ws: wss:] : []

  config.content_security_policy do |policy|
    policy.default_src :self
    policy.base_uri :self
    policy.object_src :none
    policy.frame_ancestors :self
    policy.form_action :self
    policy.script_src :self, *app_hosts, "https://*.googletagmanager.com"
    policy.style_src :self, *app_hosts, :unsafe_inline
    policy.font_src :self, *app_hosts, :data
    policy.img_src :self, *app_hosts, :data, :blob, "https://*.googleusercontent.com", *mapbox, *analytics
    policy.media_src :self, *app_hosts, :data, :blob
    policy.connect_src :self, *app_hosts, *mapbox, *analytics, *dev_server
    policy.worker_src :self, :blob
  end

  config.content_security_policy_nonce_generator = ->(_request) { SecureRandom.base64(16) }
  config.content_security_policy_nonce_directives = %w[script-src]
end
