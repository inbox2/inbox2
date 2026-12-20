# CSRF: skip_forgery_protection below, on purpose (see the comment there).
class ApplicationController < ActionController::Base # nosemgrep: ruby.lang.security.missing-csrf-protection
  # Stateless JSON API: auth is a bearer token (native clients) or the HttpOnly
  # session cookie (web SPA), fenced by CORS (single allowed Origin). The Rails
  # authenticity-token CSRF machinery does not apply — there are no server-rendered
  # forms — and `:null_session` actively breaks web login: on a cross-origin request
  # (browser Origin mail.inbox2.com ≠ API base_url api.inbox2.com) the request is
  # "unverified", so null_session swaps in a NullCookieJar that SILENTLY DISCARDS the
  # Set-Cookie from `set_session_cookie` → the SPA never receives its session and
  # bounces back to login on refresh. CSRF is instead defended by the cookie's
  # SameSite=Lax (never sent on cross-site POSTs) + the CORS allow-list, and by
  # cookie_origin_ok? below for the same-site hosts Lax lets through.
  skip_forgery_protection

  # Web SPA session cookie. The browser stores the session token here (HttpOnly,
  # so XSS can't read it) instead of localStorage; native clients (desktop / CLI /
  # mobile) keep using the Authorization: Bearer header. Host-only (no Domain) so
  # it works both in dev (browser sees localhost) and prod (api.inbox2.com, which
  # is same-site as mail.inbox2.com → SameSite=Lax is sent cross-subdomain yet
  # blocks cross-site CSRF).
  SESSION_COOKIE = :inbox2_session

  # ── Second factor (C14) ────────────────────────────────────────────────
  # A session passes its second factor at sign-in (a code, a passkey, a
  # recovery code, a provider or SSO) or later through second_factor#verify.
  # Until then it may call only what is listed here, as "controller#action".
  SECOND_FACTOR_REQUIRED = "second_factor_required".freeze
  # The person has a factor and has not shown it: verify, or sign out.
  SECOND_FACTOR_VERIFY_ACTIONS = %w[auth#logout second_factor#show second_factor#verify].freeze
  # An owner or admin with no factor yet: reads, and what it takes to set one up.
  SECOND_FACTOR_ENROL_ACTIONS = (SECOND_FACTOR_VERIFY_ACTIONS + %w[
    totp#enroll totp#verify webauthn#registration_options webauthn#register cable_tickets#create
  ]).freeze
  # An owner or admin makes a new key or links a device from a verified
  # session only, never with another key. Keys that exist keep working.
  SECOND_FACTOR_SESSION_ACTIONS = %w[api_keys#create device_link#authorize].freeze

  rescue_from ActiveRecord::RecordNotFound, with: :not_found
  rescue_from ActiveRecord::RecordInvalid, with: :unprocessable
  rescue_from ActionController::ParameterMissing, with: :bad_request
  # A before_destroy guard said no (e.g. a member whose Disk C:\ is not reassigned yet).
  rescue_from ActiveRecord::RecordNotDestroyed, with: :not_destroyed

  private

  def not_found
    render json: ErrorSerializer.serialize("Not found", status: 404), status: :not_found
  end

  def unprocessable(exception)
    render json: ErrorSerializer.serialize(exception.record.errors.full_messages, status: 422), status: :unprocessable_content
  end

  def not_destroyed(exception)
    messages = exception.record&.errors&.full_messages.presence || [exception.message]
    render json: ErrorSerializer.serialize(messages, status: 422), status: :unprocessable_content
  end

  def bad_request(exception)
    render json: ErrorSerializer.serialize(exception.message, status: 400), status: :bad_request
  end

  # The session cookie counts on a write only when the request comes from one
  # of our web origins. SameSite=Lax still sends the cookie on a form POST from
  # any same-site host (the marketing site, a tracking host), so the Origin
  # header decides. A bearer token is not sent by a browser on its own: no check.
  def cookie_origin_ok?
    return true if request.get? || request.head? || request.options?
    return true if bearer_token.present? || cookies[SESSION_COOKIE].blank?

    origin = request.headers["Origin"].presence || referer_origin
    Rails.configuration.x.allowed_origins.include?(origin)
  end

  def referer_origin
    uri = URI.parse(request.referer.to_s)
    "#{uri.scheme}://#{uri.host}#{":#{uri.port}" unless uri.port == uri.default_port}" if uri.host
  rescue URI::InvalidURIError
    nil
  end

  def current_user
    @current_user ||= authenticate_user
  end

  def authenticate_user!
    return render json: ErrorSerializer.serialize("Forbidden", status: 403), status: :forbidden unless cookie_origin_ok?

    return render json: ErrorSerializer.serialize("Unauthorized", status: 401), status: :unauthorized unless current_user

    enforce_second_factor!
  end

  # The one second-factor gate for every signed-in request.
  def enforce_second_factor!
    action = "#{controller_path.delete_prefix('api/v1/')}##{action_name}"
    allowed =
      if current_api_key
        SECOND_FACTOR_SESSION_ACTIONS.exclude?(action) || !current_user.second_factor_required?
      elsif current_session.second_factor_passed?
        true
      elsif current_user.second_factor_enrolled?
        SECOND_FACTOR_VERIFY_ACTIONS.include?(action)
      else
        request.get? || request.head? || SECOND_FACTOR_ENROL_ACTIONS.include?(action) ||
          !current_user.second_factor_required?
      end
    render_second_factor_required unless allowed
  end

  def render_second_factor_required
    message = current_user.second_factor_enrolled? ? "Confirm your second factor to continue." : "Owners and admins must set up a second factor first."
    render json: ErrorSerializer.serialize(message, status: 403, code: SECOND_FACTOR_REQUIRED), status: :forbidden
  end

  def authenticate_user
    # Header first (native clients + personal ink_ API keys); fall back to the
    # HttpOnly session cookie (web SPA). Only session tokens are ever set in the
    # cookie — ink_ keys are header-only.
    # The cookie is not a credential on a write from a foreign origin, so a
    # public action that reads current_user sees nobody there either.
    token = bearer_token.presence || (cookies[SESSION_COOKIE].presence if cookie_origin_ok?)
    return nil unless token

    # Web sessions first; then personal API keys (ink_…), which let standalone
    # desktop clients reach user-scoped endpoints (image proxy, push) without a
    # browser session. See ApiKey.authenticate.
    session = Session.find_by_token(token)
    if session&.active?
      session.touch(:last_active_at)
      @current_session = session
      return session.user
    end

    key = ApiKey.authenticate(token)
    return nil unless key

    @current_api_key = key
    key.user
  end

  def bearer_token
    request.headers["Authorization"]&.split(" ")&.last
  end

  # The personal API key that authenticated this request, or nil for web/session
  # auth. Used to enforce per-key scopes (see BaseController#enforce_api_key_scope!).
  attr_reader :current_api_key

  # The web/native session that authenticated this request, or nil for API keys.
  attr_reader :current_session

  # One row in the security event trail (H8). No secret goes into the metadata.
  def security_event(kind, user: current_user, organization: nil, **metadata)
    SecurityEvent.record(kind, user: user, organization: organization, request: request, **metadata)
  end

  # via: how the person signed in ("password", "passkey", "saml", a provider name).
  # reauthenticated: the sign-in itself proved who this is without a password
  # (provider, SSO or passkey). Account deletion accepts a recent one as proof,
  # and it counts as a passed second factor: the identity provider carries it.
  # second_factor: a code or a recovery code came with the password.
  # pending: the password was right and the factor is still owed. The token goes
  # back in the body only, and is good for verifying and signing out (C14).
  def create_session_for(user, via:, reauthenticated: false, second_factor: false, pending: false)
    passed = reauthenticated || second_factor
    session = user.sessions.create!(
      ip_address: request.remote_ip,
      user_agent: request.user_agent,
      last_active_at: Time.current,
      reauthenticated_at: (Time.current if reauthenticated),
      second_factor_at: (Time.current if passed)
    )
    return session if pending

    # Sessions still waiting for the factor are of no use once one has passed.
    user.sessions.where(second_factor_at: nil).delete_all if passed && user.second_factor_enrolled?
    # The Pushleft Admin page lists people on this, newest first.
    user.update_column(:last_sign_in_at, Time.current)
    set_session_cookie(session.raw_token)
    security_event(SecurityEvent::SIGN_IN, user: user, method: via)
    session
  end

  # Store the session token in the HttpOnly cookie for the web SPA. Native clients
  # ignore the Set-Cookie and use the bearer token returned in the JSON body.
  def set_session_cookie(raw_token)
    cookies[SESSION_COOKIE] = {
      value: raw_token,
      httponly: true,
      secure: request.ssl?, # https in prod; off for local http dev
      same_site: :lax,
      expires: 30.days.from_now
    }
  end

  def clear_session_cookie
    cookies.delete(SESSION_COOKIE)
  end
end
