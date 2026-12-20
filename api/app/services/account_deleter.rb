# A person deletes their own account (G9). Refused while they are the only
# owner of a team or own an agency: that has to be passed on or deleted first.
#
# Order: provider grants are revoked first (calls to Google and Dropbox cannot
# be rolled back, and a revoked grant on a kept account only means "connect
# again"). Then one transaction: out of every team through UserOffboarder (the
# team keeps its mail, the old addresses bounce), then the user row, which
# takes sessions, API keys, push devices, push subscriptions, passkeys and the
# personal workspace with it. Last, open clients are told to sign out.
class AccountDeleter
  Refused = Class.new(StandardError)

  # How recent a provider, SSO or passkey sign-in must be to stand in for the password.
  REAUTH_WINDOW = 10.minutes

  def initialize(user)
    @user = user
  end

  def call
    refuse_sole_owner!
    memberships = @user.memberships.to_a

    ConferencingConnection.where(membership: memberships).destroy_all
    Disk::ImportConnection.where(membership: memberships).destroy_all

    ActiveRecord::Base.transaction do
      UserOffboarder.new(
        user: @user, organizations: @user.organizations.teams.to_a, acting_user: @user,
        data_handling: UserOffboarder::ARCHIVE, alias_handling: MailboxAlias::MODE_BOUNCE
      ).call
      @user.reload.destroy!
    end
    SessionRevoker.revoke_user!(@user, reason: "account_deleted")
  end

  private

  def refuse_sole_owner!
    owned = @user.memberships.active.owners.includes(:organization).map(&:organization).select { |org| org.personal_user_id.nil? }
    sole = owned.reject do |org|
      org.memberships.active.owners.where.not(user_id: @user.id).exists?
    end
    if sole.any?
      raise Refused, "You are the only owner of #{sole.map(&:name).to_sentence}. Make someone else an owner or delete it first."
    end
    raise Refused, "You own an agency. Pass it on or delete it first." if @user.owned_agencies.exists?
  end
end
