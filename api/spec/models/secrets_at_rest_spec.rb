require "rails_helper"

# C7 step 1: bearer tokens are stored as digests, customer secrets encrypted.
RSpec.describe "Secrets at rest" do
  def raw_row(record)
    record.class.connection.select_value(
      "SELECT row_to_json(t)::text FROM #{record.class.table_name} t WHERE id = #{record.id}"
    )
  end

  it "keeps no clear session, reset or waitlist token, and still finds each by its token" do
    user = create(:user)
    session = user.sessions.create!
    reset = user.generate_reset_token!
    signup = create(:waitlist_signup)
    invite = signup.generate_invite_token!

    expect(raw_row(session)).not_to include(session.raw_token)
    expect(raw_row(user)).not_to include(reset)
    expect(raw_row(signup)).not_to include(invite)
    expect(Session.find_by_token(session.raw_token)).to eq(session)
    expect(User.find_by_reset_token(reset)).to eq(user)
    expect(user.reset_token_matches?(reset)).to be(true)
    expect(WaitlistSignup.find_redeemable_by_token(invite)).to eq(signup)
  end

  it "still redeems a clear token an old pod wrote" do
    user = create(:user)
    user.update_columns(reset_token: "legacy-reset", reset_token_expires_at: 1.hour.from_now)
    signup = create(:waitlist_signup, status: WaitlistSignup::STATUS_INVITED, invited_at: Time.current)
    signup.update_columns(invite_token: "legacy-invite")

    expect(User.find_by_reset_token("legacy-reset")).to eq(user)
    expect(user.reset_token_matches?("legacy-reset")).to be(true)
    expect(WaitlistSignup.find_redeemable_by_token("legacy-invite")).to eq(signup)
  end

  it "encrypts a webhook secret, and reads one stored before encryption" do
    org = create(:organization)
    webhook = Webhook.create!(organization: org, url: "https://hooks.lantern.test/in", secret: "whsec-lantern")
    expect(raw_row(webhook)).not_to include("whsec-lantern")
    expect(webhook.reload.secret).to eq("whsec-lantern")

    Webhook.connection.execute("UPDATE webhooks SET secret = 'whsec-old' WHERE id = #{webhook.id}")
    expect(webhook.reload.secret).to eq("whsec-old")
    webhook.encrypt
    expect(raw_row(webhook)).not_to include("whsec-old")
  end

  [[DeliveryChannel, { name: "Relay", kind: DeliveryChannel::KIND_SMTP_RELAY }, "password"],
   [Integration, { name: "Chat", provider: Integration::PROVIDER_SLACK }, "webhook_url"]].each do |model, attrs, secret_key|
    it "encrypts the #{model.name} config, and reads a clear one from before" do
      record = model.create!(organization: create(:organization), config: { secret_key => "s3cret-shipyard", "host" => "smtp.shipyard.test" }, **attrs)
      expect(raw_row(record)).not_to include("s3cret-shipyard")
      expect(record.read_attribute(:config)).to eq({})
      expect(model.find(record.id).config).to eq(secret_key => "s3cret-shipyard", "host" => "smtp.shipyard.test")

      # A row from before the encrypted column: the clear jsonb still reads,
      # and the migration's backfill (update_columns) stores it encrypted.
      model.where(id: record.id).update_all(encrypted_config: nil, config: { secret_key => "old-orchard" })
      old = model.find(record.id)
      expect(old.config).to eq(secret_key => "old-orchard")
      old.update_columns(encrypted_config: old.read_attribute(:config).to_json)
      expect(model.connection.select_value("SELECT encrypted_config FROM #{model.table_name} WHERE id = #{record.id}")).not_to include("old-orchard")
      expect(model.find(record.id).config).to eq(secret_key => "old-orchard")
    end
  end
end
