# The credential vault is retired (owner decision D7, 2026-12-20): no client
# reads or writes it. Delete every stored blob; the tables go one release later.
# Data only.
class PurgeCredentialVault < ActiveRecord::Migration[8.1]
  def up
    PurgeCredentialVaultJob.perform_now
  end

  def down; end
end
