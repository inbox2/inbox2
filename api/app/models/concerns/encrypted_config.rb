# A `config` hash that holds the customer's secrets, kept encrypted in the text
# column `encrypted_config` (C7). `encrypts` needs a text column, and `config`
# is jsonb, so the hash is stored as encrypted JSON next to it.
module EncryptedConfig
  extend ActiveSupport::Concern

  # The clear jsonb column from before 2026-12-20. It is read only for a row
  # that has no encrypted value yet, and emptied on the next write. Drop it in
  # the next release (D12).
  LEGACY_CLEAR_CONFIG_COLUMN = :config

  included { encrypts :encrypted_config }

  def config
    encrypted_config.present? ? JSON.parse(encrypted_config) : read_attribute(LEGACY_CLEAR_CONFIG_COLUMN)
  end

  def config=(value)
    self.encrypted_config = (value || {}).to_h.to_json
    write_attribute(LEGACY_CLEAR_CONFIG_COLUMN, {})
  end
end
