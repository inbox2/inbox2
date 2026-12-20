# Mails a teammate invitation. Takes ids, never the accept link: job arguments
# are stored in the queue table.
class MemberInviteJob < ApplicationJob
  queue_as :default

  retry_on StandardError, wait: :polynomially_longer, attempts: 5

  def perform(email, inviter_id, membership_ids)
    InviteMailerService.deliver(email: email, inviter: User.find_by(id: inviter_id),
                                invites: Membership.invited.where(id: membership_ids).order(:id).to_a)
  end
end
