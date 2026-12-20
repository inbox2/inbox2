# A row of the retired credential vault (owner decision D7, 2026-12-20): a
# device's encrypted backup of one connected mailbox's credentials. Nothing
# writes or reads it now: the API answers 410 (StoredCredentialsController) and
# PurgeCredentialVaultJob emptied the table. The model stays for that job.
class StoredCredential < ApplicationRecord
  include HasPublicId
  key_prefix "scr"

  PROVIDER_GMAIL = "gmail".freeze
  PROVIDER_MICROSOFT = "microsoft".freeze
  PROVIDER_IMAP = "imap".freeze
  PROVIDER_INSTAGRAM = "instagram".freeze
  PROVIDER_MESSENGER = "messenger".freeze
  PROVIDER_WHATSAPP = "whatsapp".freeze
  PROVIDERS = [
    PROVIDER_GMAIL, PROVIDER_MICROSOFT, PROVIDER_IMAP,
    PROVIDER_INSTAGRAM, PROVIDER_MESSENGER, PROVIDER_WHATSAPP
  ].freeze

  belongs_to :user

  validates :provider, presence: true, inclusion: { in: PROVIDERS }
  validates :external_email, presence: true
  validates :blob, presence: true
  validates :blob_nonce, presence: true
  validates :external_email, uniqueness: { scope: [:user_id, :provider] }
end
