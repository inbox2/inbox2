require "active_support/core_ext/integer/time"

Rails.application.configure do
  # Settings specified here will take precedence over those in config/application.rb.

  # Code is not reloaded between requests.
  config.enable_reloading = false

  # Eager load code on boot for better performance and memory savings (ignored by Rake tasks).
  config.eager_load = true

  # Full error reports are disabled.
  config.consider_all_requests_local = false

  # Turn on fragment caching in view templates.
  config.action_controller.perform_caching = true

  # Cache assets for far-future expiry since they are all digest stamped.
  config.public_file_server.headers = { "cache-control" => "public, max-age=#{1.year.to_i}" }

  # Enable serving of images, stylesheets, and JavaScripts from an asset server.
  # config.asset_host = "http://assets.example.com"

  # Assume all access to the app is happening through a SSL-terminating reverse proxy.
  config.assume_ssl = true

  # Force all access to the app over SSL, use Strict-Transport-Security, and use secure cookies.
  config.force_ssl = true

  # Trust the ingress / edge proxy hops so request.remote_ip resolves to the real
  # client (rate limits and audit rows key on it).
  # TRUSTED_PROXIES is a comma-separated CIDR list of the ingress + Cloudflare ranges.
  if (proxies = ENV["TRUSTED_PROXIES"]).present?
    require "ipaddr"
    config.action_dispatch.trusted_proxies =
      proxies.split(",").map(&:strip).reject(&:blank?).filter_map { |cidr| IPAddr.new(cidr) rescue nil }
  end

  # Skip http-to-https redirect for the default health check endpoint.
  # config.ssl_options = { redirect: { exclude: ->(request) { request.path == "/up" } } }

  # ActionCable (PushSyncChannel): connections authenticate with a bearer token,
  # and the desktop webview / dev frontends connect from origins that don't match
  # the API host (localhost dev servers, tauri://localhost). Allow them via a
  # comma-separated env list; when unset, Rails keeps its same-origin default.
  cable_origins = ENV.fetch("CABLE_ALLOWED_ORIGINS", "").split(",").map(&:strip).reject(&:empty?)
  config.action_cable.allowed_request_origins = cable_origins if cable_origins.any?

  # Log to STDOUT with the current request id as a default log tag.
  config.log_tags = [ :request_id ]
  config.logger   = ActiveSupport::TaggedLogging.logger(STDOUT)

  # Change to "debug" to log everything (including potentially personally-identifiable information!).
  config.log_level = ENV.fetch("RAILS_LOG_LEVEL", "info")

  # Prevent health checks from clogging up the logs.
  config.silence_healthcheck_path = "/up"

  # Don't log any deprecations.
  config.active_support.report_deprecations = false

  # Replace the default in-process memory cache store with a durable alternative.
  config.cache_store = :solid_cache_store

  # Replace the default in-process and non-durable queuing backend for Active Job.
  config.active_job.queue_adapter = :solid_queue
  config.solid_queue.connects_to = { database: { writing: :queue } }
  # Finished job rows (their arguments can name mail) are cleared after a day by
  # the hourly clear_solid_queue_finished_jobs entry in config/recurring.yml;
  # failed ones after 7 days by clear_solid_queue_failed_jobs.
  config.solid_queue.clear_finished_jobs_after = 1.day

  # Enable locale fallbacks for I18n (makes lookups for any locale fall back to
  # the I18n.default_locale when a translation cannot be found).
  config.i18n.fallbacks = true

  # Do not dump schema after migrations.
  config.active_record.dump_schema_after_migration = false

  # Only use :id for inspections in production.
  config.active_record.attributes_for_inspect = [ :id ]

  # Enable DNS rebinding protection and other `Host` header attacks.
  # config.hosts = [
  #   "example.com",     # Allow requests from example.com
  #   /.*\.example\.com/ # Allow requests from subdomains like `www.example.com`
  # ]
  #
  # Skip DNS rebinding protection for the default health check endpoint.
  # config.host_authorization = { exclude: ->(request) { request.path == "/up" } }
end
