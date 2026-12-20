# Mails a waitlist invitation. Takes the signup id, never the link: job
# arguments are stored in the queue table.
class WaitlistInviteJob < ApplicationJob
  queue_as :default

  retry_on StandardError, wait: :polynomially_longer, attempts: 5

  def perform(signup_id)
    WaitlistMailerService.deliver_invite(WaitlistSignup.find_by(id: signup_id))
  end
end
