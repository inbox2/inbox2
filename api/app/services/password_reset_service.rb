# Queues the password-reset mail for a user (Messy, the "password.reset"
# template); PasswordResetJob makes the token and sends it. Used by the public
# reset-request endpoint and the reset action of the Pushleft Admin page.
# Returns false (no mail) when the user has no billing_email to send to.
#
# NOTE: the "password.reset" template + its variables ({ name, reset_url, token })
# must exist on the Messy account the API key belongs to.
class PasswordResetService
  TEMPLATE = "password.reset".freeze

  def self.call(user)
    new(user).call
  end

  def initialize(user)
    @user = user
  end

  def call
    return false if @user.blank? || @user.billing_email.blank?

    # The job gets the user id and makes the token itself: the database keeps
    # only its digest, so the raw token is in the mail and nowhere else (no
    # job row, no log line).
    PasswordResetJob.perform_later(@user.id)
    true
  end

  # Runs in PasswordResetJob. A newer request's mail replaces this link.
  def deliver
    return unless @user&.billing_email.present?

    token = @user.generate_reset_token!
    MessyClient.new.trigger(
      trigger: TEMPLATE,
      to: @user.billing_email,
      channel: "email",
      data: {
        name: @user.display_name.presence || @user.username,
        reset_url: reset_url(token),
        token: token
      }
    )
  end

  private

  def reset_url(token)
    base = ENV.fetch("WEB_APP_URL", "https://app.inbox2.com").chomp("/")
    "#{base}/reset-password?token=#{token}"
  end
end
