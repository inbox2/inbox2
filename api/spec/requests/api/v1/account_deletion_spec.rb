require "rails_helper"

# G9: a person deletes their own account, after a fresh proof of identity.
RSpec.describe "DELETE /api/v1/account", type: :request do
  let(:password) { "a-long-password-7" }
  let(:user) { create(:user, username: "leaver", password: password) }
  let(:headers) { auth_headers(user) }

  def provider_session(at)
    session = user.sessions.create!(ip_address: "127.0.0.1", user_agent: "RSpec", last_active_at: Time.current,
                                    reauthenticated_at: at)
    { "Authorization" => "Bearer #{session.raw_token}" }
  end

  it "refuses a wrong password and keeps the account" do
    delete "/api/v1/account", params: { current_password: "not-the-password" }, headers: headers, as: :json

    expect(response).to have_http_status(:forbidden)
    expect(response.parsed_body).to include("code" => "reauthentication_required")
    expect(User.exists?(user.id)).to be(true)
  end

  it "refuses a provider-only person without a recent sign-in, and passes with one" do
    delete "/api/v1/account", headers: provider_session(11.minutes.ago), as: :json
    expect(response).to have_http_status(:forbidden)
    expect(response.parsed_body["errors"].first["message"]).to eq("Sign in again to delete your account")

    delete "/api/v1/account", headers: headers, as: :json # an ordinary session, no password sent
    expect(response).to have_http_status(:forbidden)
    expect(User.exists?(user.id)).to be(true)

    delete "/api/v1/account", headers: provider_session(2.minutes.ago), as: :json
    expect(response).to have_http_status(:no_content)
    expect(User.exists?(user.id)).to be(false)
  end

  it "stamps the session of a provider sign-in" do
    allow(OauthVerifier).to receive(:verify)
      .and_return(OauthVerifier::Identity.new(uid: "uid-lantern", email: "pat@lantern.test", name: "Pat"))

    post "/api/v1/auth/oauth/callback", params: { provider: OauthIdentity::PROVIDER_GOOGLE, access_token: "tok" }, as: :json

    expect(response).to have_http_status(:ok)
    expect(Session.find_by_token(response.parsed_body["token"]).reauthenticated_at).to be_within(5.seconds).of(Time.current)
  end

  it "refuses the only owner of a team until ownership is passed on" do
    org = create(:organization, owner: user, name: "Shipyard")
    create(:membership, user: user, organization: org, role: Membership::ROLE_OWNER)
    other = create(:membership, organization: org, role: Membership::ROLE_ADMIN)

    delete "/api/v1/account", params: { current_password: password }, headers: headers, as: :json
    expect(response).to have_http_status(:conflict)
    expect(response.parsed_body).to include("code" => "sole_owner")
    expect(response.parsed_body["errors"].first["message"])
      .to eq("You are the only owner of Shipyard. Make someone else an owner or delete it first.")
    expect(User.exists?(user.id)).to be(true)

    other.update!(role: Membership::ROLE_OWNER)
    delete "/api/v1/account", params: { current_password: password }, headers: headers, as: :json
    expect(response).to have_http_status(:no_content)
    expect(org.reload.owner_id).to eq(other.user_id)
  end

  it "removes everything that signs in or points at the person" do
    org = create(:organization, name: "Orchard")
    membership = create(:membership, user: user, organization: org)
    domain = org.domains.first
    create(:mailbox, membership: membership, domain: domain, local_part: "leaver")
    api_key = user.api_keys.create!(name: "Laptop", device_platform: DeviceLinkRequest::PLATFORM_DESKTOP)
    mail_password = membership.mail_client_passwords.create!(name: "Mail app")
    create(:push_device, user: user)
    create(:channel_push_subscription, user: user)
    ConferencingConnection.create!(membership: membership, provider: OauthProvider::GOOGLE, refresh_token: "refresh-lantern")
    ExternalBusyBlock.create!(organization: org, membership: membership, source: "laptop",
                              start_at: 1.hour.from_now, end_at: 2.hours.from_now)
    user.webauthn_credentials.create!(external_id: "cred-1", public_key: "pk", sign_count: 0)

    # A person with a passkey shows a second factor at sign-in: here a recovery code.
    post "/api/v1/auth/login", params: { username: "leaver", password: password,
                                         recovery_code: user.generate_recovery_codes!.first }, as: :json
    cookie = response.cookies[ApplicationController::SESSION_COOKIE.to_s]
    expect(cookie).to be_present

    delete "/api/v1/account", params: { current_password: password }, headers: headers, as: :json
    expect(response).to have_http_status(:no_content)

    expect(OauthProvider).to have_received(:revoke).with(OauthProvider::GOOGLE, refresh_token: "refresh-lantern")
    expect(User.exists?(user.id)).to be(false)
    expect(Session.where(user_id: user.id)).not_to exist
    expect(ApiKey.where(user_id: user.id)).not_to exist
    expect(MailClientPassword.where(id: mail_password.id)).not_to exist
    expect(PushDevice.where(user_id: user.id)).not_to exist
    expect(ChannelPushSubscription.where(user_id: user.id)).not_to exist
    expect(ConferencingConnection.where(membership_id: membership.id)).not_to exist
    expect(ExternalBusyBlock.where(membership_id: membership.id)).not_to exist
    expect(WebauthnCredential.where(user_id: user.id)).not_to exist
    expect(Membership.where(user_id: user.id)).not_to exist
    # The team stays, and the old address bounces.
    expect(org.reload.mailbox_aliases.sole).to have_attributes(local_part: "leaver", mode: MailboxAlias::MODE_BOUNCE)

    # The old cookie and the old API key are both dead.
    get "/api/v1/account", headers: { "Cookie" => "#{ApplicationController::SESSION_COOKIE}=#{cookie}" }
    expect(response).to have_http_status(:unauthorized)
    get "/api/v1/account", headers: { "Authorization" => "Bearer #{api_key.raw_token}" }
    expect(response).to have_http_status(:unauthorized)
  end
end
