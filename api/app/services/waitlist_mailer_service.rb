# Composes + dispatches the waitlist transactional emails through Messy. Both
# bodies are on-brand HTML rendered from in-repo ERB templates (app/views/
# waitlist_mailer/*) and sent raw via MessyClient#send_message — so the design
# lives in the repo; only the from-identity stays fixed on the Messy account.
# Sends run off the request thread, in MessyTriggerJob and WaitlistInviteJob.
class WaitlistMailerService
  # Tell the operator (WAITLIST_NOTIFY_EMAIL) that a new prospect signed up.
  # No address set: no notification, the signup is still in the Admin page.
  def self.notify_signup(signup)
    to = ENV["WAITLIST_NOTIFY_EMAIL"].presence or return

    MessyTriggerJob.perform_later(
      "send_message",
      to: to,
      subject: "New inbox2 waitlist signup — #{signup.name}",
      body: render("admin_notification", signup: signup)
    )
  end

  # Email the prospect their single-use account-creation link. The request
  # marks the signup invited; WaitlistInviteJob makes the link, so the raw token
  # is in the mail and in no queue row.
  def self.send_invite(signup, invited_by: nil)
    signup.generate_invite_token!(invited_by: invited_by)
    WaitlistInviteJob.perform_later(signup.id)
  end

  # Runs in WaitlistInviteJob. A new token each run: an earlier mail's link stops working.
  def self.deliver_invite(signup)
    return unless signup&.status == WaitlistSignup::STATUS_INVITED

    token = signup.generate_invite_token!(invited_by: signup.invited_by)
    MessyClient.new.send_message(
      to: signup.email,
      subject: "You're in — create your inbox2 account",
      body: render("invite", signup: signup, invite_url: invite_url(token))
    )
  end

  def self.render(template, **locals)
    ApplicationController.renderer.render(
      template: "waitlist_mailer/#{template}",
      formats: [:html],
      layout: false,
      locals: locals
    )
  end
  private_class_method :render

  def self.invite_url(token)
    base = ENV.fetch("WEB_APP_URL", "https://app.inbox2.com").chomp("/")
    "#{base}/signup?invite=#{token}"
  end
  private_class_method :invite_url
end
