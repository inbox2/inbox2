# The mail an invite job sends, taken at the Messy client: the queue row holds
# ids only, never the link. Runs the queued invite jobs and returns the last
# mail as { to:, subject:, body: }.
module InviteMail
  def mailed_invite(job = MemberInviteJob)
    mail = nil
    messy = instance_double(MessyClient)
    allow(MessyClient).to receive(:new).and_return(messy)
    allow(messy).to receive(:send_message) { |**args| mail = args }
    perform_enqueued_jobs(only: job)
    mail
  end
end

RSpec.configure do |config|
  config.include InviteMail, type: :request
end
