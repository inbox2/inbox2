require "rails_helper"

# C14 / D10: owners and admins need a second factor; a person who has one
# shows it before a password session is of any use.
RSpec.describe "Second factor", type: :request do
  let(:org) { create(:organization, name: "Orchard") }
  let(:admin) { create(:user, username: "orchard_admin") }
  let(:member) { create(:user, username: "orchard_member") }
  let(:write) { ->(headers) { patch "/api/v1/account", params: { display_name: "Renamed" }, headers: headers } }

  before do
    create(:membership, user: admin, organization: org, role: Membership::ROLE_ADMIN)
    create(:membership, user: member, organization: org)
  end

  def enrol_totp(headers)
    post "/api/v1/auth/2fa/totp/enroll", headers: headers
    post "/api/v1/auth/2fa/totp/verify", params: { code: ROTP::TOTP.new(response.parsed_body["secret"]).now }, headers: headers
    response.parsed_body
  end

  def totp_user(user)
    user.update!(totp_secret: ROTP::Base32.random, totp_enabled: true)
    ROTP::TOTP.new(user.totp_secret)
  end

  def login(user, extra = {})
    post "/api/v1/auth/login", params: { username: user.username, password: "password12345" }.merge(extra)
    response.parsed_body
  end

  def bearer(token) = { "Authorization" => "Bearer #{token}" }

  describe "an admin with no second factor" do
    let(:headers) { auth_headers(admin, second_factor: false) }

    it "reads, is refused on a write and on an admin screen, and can set one up" do
      get "/api/v1/account", headers: headers
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["account"]["second_factor"]).to include(
        "enrolled" => false, "methods" => [], "required" => true, "satisfied" => false
      )

      write.call(headers)
      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body).to include("code" => "second_factor_required")
      get "/api/v1/orgs/#{org.key}/audit-log", headers: headers
      expect(response.parsed_body).to include("code" => "second_factor_required")
      post "/api/v1/account/api-keys", params: { name: "Laptop" }, headers: headers
      expect(response.parsed_body).to include("code" => "second_factor_required")

      body = enrol_totp(headers)
      expect(body["recovery_codes"].size).to eq(User::RECOVERY_CODE_COUNT)
      expect(body["second_factor"]).to include("enrolled" => true, "methods" => ["totp"], "satisfied" => true)

      write.call(headers)
      expect(response).to have_http_status(:ok)
      get "/api/v1/orgs/#{org.key}/audit-log", headers: headers
      expect(response).to have_http_status(:ok)
    end

    # Admin checks that do not start as require_role!: the read is refused too.
    it "is refused another member's activity feed, and reads its own" do
      theirs = Membership.find_by!(user: member, organization: org)
      mine = Membership.find_by!(user: admin, organization: org)

      get "/api/v1/orgs/#{org.key}/members/#{theirs.key}/activity", headers: headers
      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body).to include("code" => "second_factor_required")
      get "/api/v1/orgs/#{org.key}/members/#{mine.key}/activity", headers: headers
      expect(response).to have_http_status(:ok)

      get "/api/v1/orgs/#{org.key}/members/#{theirs.key}/activity", headers: auth_headers(admin)
      expect(response).to have_http_status(:ok)
      get "/api/v1/orgs/#{org.key}/members/#{mine.key}/activity", headers: auth_headers(member, second_factor: false)
      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body).not_to have_key("code")
    end

    it "keeps an existing API key working, but makes no new key with it" do
      key = admin.api_keys.create!(name: "Desk")
      write.call(bearer(key.raw_token))
      expect(response).to have_http_status(:ok)
      post "/api/v1/account/api-keys", params: { name: "Second" }, headers: bearer(key.raw_token)
      expect(response.parsed_body).to include("code" => "second_factor_required")
    end

    it "cannot remove the last factor once it has one" do
      enrol_totp(headers)
      delete "/api/v1/auth/2fa/totp", params: { password: "password12345" }, headers: headers
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["errors"].to_s).to include("Owners and admins need a second factor")
      expect(admin.reload.totp_enabled).to be(true)
    end
  end

  it "leaves a member without a factor alone" do
    headers = auth_headers(member, second_factor: false)
    write.call(headers)
    expect(response).to have_http_status(:ok)
    get "/api/v1/auth/second-factor", headers: headers
    expect(response.parsed_body["second_factor"]).to include("required" => false, "enrolled" => false)
  end

  describe "password sign-in for a person with a factor" do
    it "gives a pending session that can only verify and sign out, then a full one" do
      totp = totp_user(member)
      body = login(member)
      expect(body).to include("requires_2fa" => true, "requires_passkey" => false)
      expect(body).not_to have_key("token")
      expect(response.cookies[ApplicationController::SESSION_COOKIE.to_s]).to be_nil
      pending = bearer(body["second_factor_token"])

      get "/api/v1/account", headers: pending
      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body).to include("code" => "second_factor_required")
      get "/api/v1/auth/second-factor", headers: pending
      expect(response.parsed_body["second_factor"]).to include("enrolled" => true, "satisfied" => false)

      post "/api/v1/auth/second-factor/verify", params: { code: "000000" }, headers: pending
      expect(response).to have_http_status(:unprocessable_content)
      post "/api/v1/auth/second-factor/verify", params: { code: totp.now }, headers: pending
      expect(response).to have_http_status(:ok)
      expect(response.parsed_body["second_factor"]).to include("satisfied" => true)
      expect(response.cookies[ApplicationController::SESSION_COOKIE.to_s]).to eq(body["second_factor_token"])
      get "/api/v1/account", headers: pending
      expect(response).to have_http_status(:ok)
    end

    it "stops taking codes after too many wrong ones" do
      allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new)
      totp = totp_user(member)
      pending = bearer(login(member)["second_factor_token"])
      Api::V1::SecondFactorController::WRONG_CODE_LIMIT.times do
        post "/api/v1/auth/second-factor/verify", params: { code: "000000" }, headers: pending
      end
      post "/api/v1/auth/second-factor/verify", params: { code: totp.now }, headers: pending
      expect(response).to have_http_status(:too_many_requests)
    end

    it "signs in at once with the code, and a recovery code works once" do
      totp = totp_user(member)
      codes = member.generate_recovery_codes!
      expect(member.reload.recovery_code_digests).not_to include(*codes)

      expect(login(member, totp_code: totp.now)["token"]).to be_present
      expect(login(member, recovery_code: codes.first.upcase)["token"]).to be_present
      login(member, recovery_code: codes.first)
      expect(response).to have_http_status(:unauthorized)
      expect(member.reload.recovery_code_digests.size).to eq(User::RECOVERY_CODE_COUNT - 1)
    end
  end

  it "counts a provider sign-in as a passed factor" do
    allow(OauthVerifier).to receive(:verify).and_return(
      OauthVerifier::Identity.new(uid: "uid-lantern", email: "pat@lantern.test", name: "Pat")
    )
    identity = admin.oauth_identities.create!(provider: OauthIdentity::PROVIDER_GOOGLE, uid: "uid-lantern", email: "pat@lantern.test")
    post "/api/v1/auth/oauth/callback", params: { provider: identity.provider, access_token: "at" }
    headers = bearer(response.parsed_body["token"])

    get "/api/v1/auth/second-factor", headers: headers
    expect(response.parsed_body["second_factor"]).to include("enrolled" => false, "required" => true, "satisfied" => true)
    write.call(headers)
    expect(response).to have_http_status(:ok)
  end

  describe "reset by an owner" do
    let(:owner) { create(:user, username: "orchard_owner") }
    let(:headers) { auth_headers(owner) }

    before { create(:membership, user: owner, organization: org, role: Membership::ROLE_OWNER) }

    it "takes the member's factor away, and refuses a person of another organization" do
      totp_user(member)
      target = org.memberships.find_by!(user: member)
      delete "/api/v1/orgs/#{org.key}/members/#{target.key}/second-factor", headers: headers
      expect(response).to have_http_status(:no_content)
      expect(member.reload.second_factor_enrolled?).to be(false)
      expect(SecurityEvent.where(kind: SecurityEvent::SECOND_FACTOR_RESET, user: member, organization: org)).to exist

      create(:membership, user: admin, organization: create(:organization, name: "Shipyard"))
      delete "/api/v1/orgs/#{org.key}/members/#{org.memberships.find_by!(user: admin).key}/second-factor", headers: headers
      expect(response).to have_http_status(:unprocessable_content)
    end

    it "is not for an admin" do
      delete "/api/v1/orgs/#{org.key}/members/#{org.memberships.find_by!(user: member).key}/second-factor",
        headers: auth_headers(admin)
      expect(response).to have_http_status(:forbidden)
    end
  end
end
