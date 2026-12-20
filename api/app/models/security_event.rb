# One line per security-relevant thing that happened to an account or an
# organization (H8): who, what, from where. Never a password, a token or a
# code. Read by the person (their own) and by an org's owners and admins.
# No foreign keys: a row outlives nothing it should not, and
# SecurityEventPruneJob deletes rows older than RETENTION.
class SecurityEvent < ApplicationRecord
  key_prefix "sev"

  RETENTION = 400.days
  USER_AGENT_MAX = 255

  KINDS = %w[
    sign_in sign_in_failed sign_out
    password_changed password_reset
    second_factor_enrolled second_factor_verified second_factor_failed second_factor_removed second_factor_reset
    api_key_created api_key_revoked device_linked mail_client_password_created
    account_deleted owner_changed role_changed
    oauth_connected oauth_disconnected
  ].freeze
  KINDS.each { |kind| const_set(kind.upcase, kind) }

  belongs_to :user, optional: true
  belongs_to :organization, optional: true

  validates :kind, inclusion: { in: KINDS }

  # What an owner or admin of the org sees: the org's own events, and the
  # account-level ones (sign-ins, password and factor changes) of its members.
  scope :for_organization, lambda { |org|
    where(organization_id: org.id).or(
      where(organization_id: nil, user_id: org.memberships.where(status: Membership::STATUS_ACTIVE).select(:user_id))
    )
  }

  # The one way to write a row. It never raises: a sign-in must not fail
  # because its log line did.
  def self.record(kind, user: nil, organization: nil, request: nil, **metadata)
    create!(kind: kind, user: user, organization: organization,
            ip_address: request&.remote_ip, user_agent: request&.user_agent.to_s.first(USER_AGENT_MAX).presence,
            metadata: metadata.compact)
  rescue => e
    Rails.logger.error("[SecurityEvent] #{kind} not recorded: #{e.class}: #{e.message}")
    nil
  end

  def self.prune! = where(created_at: ...RETENTION.ago).delete_all
end
