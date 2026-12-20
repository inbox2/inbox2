# Composes + dispatches the teammate-invite email through Messy, mirroring
# WaitlistMailerService: on-brand HTML rendered from an in-repo ERB template
# (app/views/invite_mailer/invite.html.erb), sent raw via MessyClient#send_message,
# off the request thread in MemberInviteJob.
class InviteMailerService
  # One email per invite batch (a person invited to several domains at once gets
  # a single message listing every new mailbox). MemberInviteJob makes the accept
  # link, so the raw token is in the mail and in no queue row.
  def self.send_invite(email:, inviter:, invites:)
    MemberInviteJob.perform_later(email, inviter.id, invites.map(&:id))
  end

  # Runs in MemberInviteJob. The link carries a token minted here on the first
  # membership; accept-invite activates ALL pending invites for that person.
  # A new token each run: an earlier mail's link stops working.
  def self.deliver(email:, inviter:, invites:)
    return if invites.empty? || inviter.nil?

    domains = invites.filter_map { |m| m.mailboxes.first&.domain&.name }
    body = render(
      "invite",
      inviter: inviter,
      addresses: invites.flat_map(&:email_addresses),
      accept_url: accept_url(invites.first.mint_invite_token!)
    )
    MessyClient.new.send_message(to: email, subject: "You've been invited to #{domains.first || 'inbox2'}", body: body)
  end

  def self.render(template, **locals)
    ApplicationController.renderer.render(
      template: "invite_mailer/#{template}",
      formats: [:html],
      layout: false,
      locals: locals
    )
  end
  private_class_method :render

  def self.accept_url(invite_token)
    base = ENV.fetch("WEB_APP_URL", "https://app.inbox2.com").chomp("/")
    "#{base}/accept-invite?invite=#{invite_token}"
  end
  private_class_method :accept_url
end
