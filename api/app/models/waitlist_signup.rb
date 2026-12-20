# A prospect who filled in the pre-launch interest form. Captured server-side,
# deduped on email (case-insensitive) without leaking existence to the public
# endpoint. An operator later flips one to "invited" from the SaaS surface, which
# mints a single-use invite_token; redeeming it at signup flips it to
# "registered" and links the created User. See docs/SaaS.md + the waitlist plan.
class WaitlistSignup < ApplicationRecord
  key_prefix "wls"

  # Lifecycle — referenced everywhere, never hardcoded as raw strings.
  STATUS_PENDING = "pending".freeze
  STATUS_INVITED = "invited".freeze
  STATUS_REGISTERED = "registered".freeze
  STATUSES = [STATUS_PENDING, STATUS_INVITED, STATUS_REGISTERED].freeze

  # "What do you do?" options on the web form (WaitlistPage INDUSTRIES) → label.
  INDUSTRY_LABELS = {
    "developer" => "Developer / Engineering",
    "designer" => "Designer",
    "founder" => "Founder / Owner",
    "product" => "Product",
    "marketing" => "Marketing",
    "sales" => "Sales",
    "support" => "Customer support",
    "operations" => "Operations",
    "agency" => "Agency / Consultancy",
    "other" => "Other"
  }.freeze

  # "Which devices will you use inbox2 on?" (WaitlistPage PLATFORMS) → label.
  PLATFORM_LABELS = {
    "macos" => "macOS",
    "windows" => "Windows",
    "iphone" => "iPhone",
    "ipad" => "iPad",
    "android" => "Android",
    "visionos" => "visionOS",
    "other" => "Other"
  }.freeze

  belongs_to :user, optional: true

  normalizes :email, with: ->(e) { e.to_s.strip.downcase }

  validates :name, presence: true
  validates :email, presence: true,
    format: { with: URI::MailTo::EMAIL_REGEXP },
    uniqueness: { case_sensitive: false }
  validates :status, inclusion: { in: STATUSES }

  scope :pending, -> { where(status: STATUS_PENDING) }
  scope :invited, -> { where(status: STATUS_INVITED) }

  # Mint (or re-mint) a single-use invite token and move to "invited". Idempotent
  # enough to support re-inviting (re-sends a fresh link).
  # Returns the raw token for the mail; only its digest is stored.
  def generate_invite_token!(invited_by: nil)
    raw = SecureRandom.urlsafe_base64(32)
    update!(
      invite_token_digest: self.class.digest_invite_token(raw),
      LEGACY_INVITE_TOKEN_COLUMN => nil,
      invited_at: Time.current,
      invited_by: invited_by,
      status: STATUS_INVITED
    )
    raw
  end

  # An invite is redeemable only while it is the active outstanding invite and
  # the prospect has not already registered.
  def invite_redeemable?
    status == STATUS_INVITED && (invite_token_digest.present? || self[LEGACY_INVITE_TOKEN_COLUMN].present?)
  end

  def industry_label
    INDUSTRY_LABELS.fetch(industry, industry.presence)
  end

  def platform_labels
    Array(platforms).map { |p| PLATFORM_LABELS.fetch(p, p) }
  end

  def mark_registered!(user)
    update!(
      user: user,
      status: STATUS_REGISTERED,
      registered_at: Time.current,
      invite_token_digest: nil,
      LEGACY_INVITE_TOKEN_COLUMN => nil
    )
  end

  # An invitation link works this long. Inviting again mints a new one.
  INVITE_TTL = 14.days

  # waitlist_signups.invite_token held the clear token before 2026-12-20.
  # Nothing writes it now; it is read only for a link an old pod mailed during
  # the rollout. Remove the fallback and drop the column in the next release
  # (C7, D12).
  LEGACY_INVITE_TOKEN_COLUMN = :invite_token

  def self.digest_invite_token(raw) = Digest::SHA256.hexdigest(raw.to_s)

  def self.find_redeemable_by_token(token)
    return nil if token.blank?

    live = invited.where(invited_at: INVITE_TTL.ago..)
    live.find_by(invite_token_digest: digest_invite_token(token)) || live.find_by(LEGACY_INVITE_TOKEN_COLUMN => token)
  end

  # Whether direct signups are gated behind an invite. Flipped off (open signups)
  # for the public prod rollout. See the INVITE_ENABLED env var.
  def self.invite_only?
    ActiveModel::Type::Boolean.new.cast(ENV.fetch("INVITE_ENABLED", "false"))
  end
end
