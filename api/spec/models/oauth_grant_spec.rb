require "rails_helper"

RSpec.describe OauthGrant do
  # The hourly purge_stale_oauth_grants entry in config/recurring.yml runs this.
  it "purge_stale! deletes expired unredeemed flows with their tokens, and nothing else" do
    abandoned = create(:oauth_grant, expires_at: 1.minute.ago)
    unredeemed = create(:oauth_grant)
    unredeemed.authorize!({ "access_token" => "access-lantern", "refresh_token" => "refresh-lantern" }, "pat@lantern.test")
    unredeemed.update!(expires_at: 1.minute.ago)
    live = create(:oauth_grant)
    consumed = create(:oauth_grant, status: OauthGrant::STATUS_CONSUMED, expires_at: 1.day.ago)

    expect(described_class.purge_stale!).to eq(2)

    expect(described_class.where(id: [ abandoned.id, unredeemed.id ])).not_to exist
    expect(described_class.where(id: [ live.id, consumed.id ]).count).to eq(2)
  end

  it "the recurring entry names a method that exists" do
    command = YAML.load_file(Rails.root.join("config/recurring.yml")).dig("production", "purge_stale_oauth_grants", "command")
    expect(command).to eq("OauthGrant.purge_stale!")
  end
end
