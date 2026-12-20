module AuthHelpers
  # second_factor: false gives a session that has not shown a second factor
  # (C14): what a password-only sign-in leaves an owner or admin with.
  def auth_headers(user, second_factor: true)
    session = user.sessions.create!(
      ip_address: "127.0.0.1",
      user_agent: "RSpec",
      last_active_at: Time.current,
      second_factor_at: (Time.current if second_factor)
    )
    { "Authorization" => "Bearer #{session.raw_token}" }
  end
end

RSpec.configure do |config|
  config.include AuthHelpers, type: :request
end
