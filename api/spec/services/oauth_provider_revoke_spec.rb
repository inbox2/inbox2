require "rails_helper"

# G7: a deleted grant ends at the provider too.
RSpec.describe "Revoke on disconnect" do
  let(:org) { create(:organization) }
  let(:membership) { create(:membership, organization: org, status: Membership::STATUS_ACTIVE) }
  let(:http) { instance_double(Net::HTTP, "open_timeout=": nil, "read_timeout=": nil) }
  let(:sent) { [] }

  before do
    allow(OauthProvider).to receive(:revoke).and_call_original
    allow(OauthProvider).to receive(:http_for).and_return(http)
    allow(http).to receive(:request) { |request| sent << request; Net::HTTPOK.new("1.1", "200", "OK") }
  end

  def conferencing(provider)
    ConferencingConnection.create!(membership: membership, provider: provider, refresh_token: "refresh-lantern")
  end

  it "Google: posts the refresh token to the revoke endpoint as a form field" do
    conferencing(OauthProvider::GOOGLE).destroy!

    expect(OauthProvider).to have_received(:http_for).with(URI("https://oauth2.googleapis.com/revoke"))
    expect(sent.sole).to be_a(Net::HTTP::Post)
    expect(sent.sole.body).to eq("token=refresh-lantern")
    expect(sent.sole["Content-Type"]).to eq("application/x-www-form-urlencoded")
    expect(ConferencingConnection.count).to eq(0)
  end

  it "Dropbox: posts to token/revoke with the access token as the bearer" do
    connection = Disk::ImportConnection.create!(
      organization: org, membership: membership, provider: OauthProvider::DROPBOX,
      reach: Disk::ImportConnection::REACH_MEMBER, refresh_token: "refresh-orchard",
      access_token: "access-orchard", access_expires_at: 1.hour.from_now
    )
    connection.destroy!

    expect(OauthProvider).to have_received(:http_for).with(URI("https://api.dropboxapi.com/2/auth/token/revoke"))
    expect(sent.sole["Authorization"]).to eq("Bearer access-orchard")
    expect(Disk::ImportConnection.count).to eq(0)
  end

  it "Microsoft: makes no call and deletes the stored tokens" do
    conferencing(OauthProvider::MICROSOFT).destroy!

    expect(sent).to be_empty
    expect(ConferencingConnection.count).to eq(0)
  end

  it "a provider failure is logged without the token and does not block the delete" do
    allow(http).to receive(:request).and_raise(Net::ReadTimeout)
    lines = []
    allow(Rails.logger).to receive(:warn) { |line| lines << line }

    conferencing(OauthProvider::GOOGLE).destroy!

    expect(ConferencingConnection.count).to eq(0)
    expect(lines.join).to include("revoke failed").and(satisfy { |text| !text.include?("refresh-lantern") })
  end
end
