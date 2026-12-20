# One-off: empties the retired credential vault (owner decision D7, 2026-12-20).
# Run by the PurgeCredentialVault migration; running it again deletes nothing.
class PurgeCredentialVaultJob < ApplicationJob
  queue_as :default

  def perform
    StoredCredential.delete_all
    CredentialVault.delete_all
  end
end
