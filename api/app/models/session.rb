class Session < ApplicationRecord
  self.ignored_columns += %w[key]

  belongs_to :user

  attr_accessor :raw_token

  before_create :generate_token_digest

  scope :active, -> { where("last_active_at > ?", 30.days.ago) }

  def active?
    last_active_at.nil? || last_active_at > 30.days.ago
  end

  # The session passed a second factor: a code, a passkey, a recovery code, or a
  # provider or SSO sign-in (the identity provider carries the factor).
  def second_factor_passed? = second_factor_at.present?

  # Signed in with the password of a person who has a second factor, and that
  # factor is not shown yet: good for verifying it and for signing out only.
  def second_factor_pending? = !second_factor_passed? && user.second_factor_enrolled?

  def pass_second_factor! = update_column(:second_factor_at, Time.current)

  def self.find_by_token(raw_token)
    return nil unless raw_token.present?

    find_by(token_digest: Digest::SHA256.hexdigest(raw_token))
  end

  private

  def generate_token_digest
    raw = SecureRandom.hex(32)
    self.raw_token = raw
    # Only the digest is stored. The clear `token` column stays empty and is
    # dropped in the next release (C7, D12).
    self.token_digest = Digest::SHA256.hexdigest(raw)
  end

  def generate_key
    # Sessions don't use public IDs
  end
end
