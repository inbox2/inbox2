# Second factor for owners and admins (C14), bearer tokens stored as digests and
# customer secrets encrypted (C7 step 1), and the security event trail (H8).
#
# No column is dropped here. The clear columns sessions.token, users.reset_token,
# waitlist_signups.invite_token, delivery_channels.config and integrations.config
# get no new values from this release on, and go in the next one.
class SecondFactorTokenDigestsAndSecurityEvents < ActiveRecord::Migration[8.1]
  def up
    add_column :sessions, :second_factor_at, :datetime, if_not_exists: true
    change_column_null :sessions, :token, true
    add_column :users, :recovery_code_digests, :string, array: true, default: [], null: false, if_not_exists: true
    add_column :users, :reset_token_digest, :string, if_not_exists: true
    add_index :users, :reset_token_digest, unique: true, where: "reset_token_digest IS NOT NULL", if_not_exists: true
    add_column :waitlist_signups, :invite_token_digest, :string, if_not_exists: true
    add_index :waitlist_signups, :invite_token_digest, unique: true, where: "invite_token_digest IS NOT NULL",
      if_not_exists: true
    add_column :delivery_channels, :encrypted_config, :text, if_not_exists: true
    add_column :integrations, :encrypted_config, :text, if_not_exists: true

    create_table :security_events, if_not_exists: true do |t|
      t.datetime :created_at, null: false
      t.string :ip_address
      t.string :key, null: false
      t.string :kind, null: false
      t.jsonb :metadata, default: {}, null: false
      t.bigint :organization_id
      t.string :user_agent
      t.bigint :user_id
      t.index :created_at
      t.index :key, unique: true
      t.index %i[organization_id created_at]
      t.index %i[user_id created_at]
    end

    # Sessions are found by digest already. Fill any old row that has none, then
    # take the clear token away: no code reads it.
    execute <<~SQL
      UPDATE sessions SET token_digest = encode(sha256(convert_to(token, 'UTF8')), 'hex')
      WHERE token_digest IS NULL AND token IS NOT NULL
    SQL
    execute "UPDATE sessions SET token = NULL WHERE token_digest IS NOT NULL"
    # A session of a person who had to show a code or a passkey at sign-in, or
    # who came in through a provider, has passed its second factor.
    execute <<~SQL
      UPDATE sessions SET second_factor_at = created_at
      WHERE second_factor_at IS NULL
        AND (reauthenticated_at IS NOT NULL
             OR user_id IN (SELECT id FROM users WHERE totp_enabled OR passkey_required))
    SQL
    # Links already mailed keep working. The pods of the old release still read
    # the clear columns while they drain, so those values stay until the drop.
    execute <<~SQL
      UPDATE users SET reset_token_digest = encode(sha256(convert_to(reset_token, 'UTF8')), 'hex')
      WHERE reset_token IS NOT NULL AND reset_token_digest IS NULL
    SQL
    execute <<~SQL
      UPDATE waitlist_signups SET invite_token_digest = encode(sha256(convert_to(invite_token, 'UTF8')), 'hex')
      WHERE invite_token IS NOT NULL AND invite_token_digest IS NULL
    SQL

    encrypt_customer_secrets
  end

  def down
    drop_table :security_events, if_exists: true
    remove_column :integrations, :encrypted_config, if_exists: true
    remove_column :delivery_channels, :encrypted_config, if_exists: true
    remove_column :waitlist_signups, :invite_token_digest, if_exists: true
    remove_column :users, :reset_token_digest, if_exists: true
    remove_column :users, :recovery_code_digests, if_exists: true
    remove_column :sessions, :second_factor_at, if_exists: true
  end

  private

  # Rows written before `encrypts` was declared are saved again, encrypted.
  def encrypt_customer_secrets
    [Webhook, DeliveryChannel, Integration].each(&:reset_column_information)
    Webhook.where.not(secret: nil).find_each(&:encrypt)
    [DeliveryChannel, Integration].each do |model|
      model.where(encrypted_config: nil).find_each do |row|
        clear = row.read_attribute(:config)
        row.update_columns(encrypted_config: clear.to_json) if clear.present?
      end
    end
  end
end
