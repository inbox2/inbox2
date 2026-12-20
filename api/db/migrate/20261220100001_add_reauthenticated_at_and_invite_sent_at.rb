# sessions.reauthenticated_at: when the person last proved who they are with a
# provider or passkey sign-in (account deletion asks for a recent one).
# memberships.invite_token_sent_at: when the invite token was minted, so it expires.
class AddReauthenticatedAtAndInviteSentAt < ActiveRecord::Migration[8.1]
  def change
    add_column :sessions, :reauthenticated_at, :datetime, if_not_exists: true
    add_column :memberships, :invite_token_sent_at, :datetime, if_not_exists: true
  end
end
