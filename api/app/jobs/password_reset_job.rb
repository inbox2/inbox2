# Mails the password-reset link. Takes the user id, never the token: job
# arguments are stored in the queue table and written to the log.
class PasswordResetJob < ApplicationJob
  queue_as :default

  retry_on StandardError, wait: :polynomially_longer, attempts: 5

  def perform(user_id)
    PasswordResetService.new(User.find_by(id: user_id)).deliver
  end
end
