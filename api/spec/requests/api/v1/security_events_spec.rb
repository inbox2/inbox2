require "rails_helper"

# H8: the security event trail.
RSpec.describe "Security events", type: :request do
  let(:org) { create(:organization, name: "Orchard") }
  let(:admin) { create(:user, username: "orchard_admin") }
  let(:member) { create(:user, username: "orchard_member") }

  before do
    create(:membership, user: admin, organization: org, role: Membership::ROLE_ADMIN)
    create(:membership, user: member, organization: org)
  end

  it "records sign-in results, sign-out, a password change and a key, with no secret" do
    post "/api/v1/auth/login", params: { username: member.username, password: "wrong-password-1" }
    post "/api/v1/auth/login", params: { username: member.username, password: "password12345" },
      headers: { "User-Agent" => "x" * 400 }
    headers = { "Authorization" => "Bearer #{response.parsed_body['token']}" }
    post "/api/v1/account/api-keys", params: { name: "Laptop" }, headers: headers
    key_token = response.parsed_body["token"]
    put "/api/v1/account/password", params: { current_password: "password12345", password: "a-new-password-22" }, headers: headers
    post "/api/v1/auth/logout", headers: headers

    events = SecurityEvent.where(user: member).order(:id)
    expect(events.pluck(:kind)).to eq(%w[sign_in_failed sign_in api_key_created password_changed sign_out])
    expect(events.first.metadata).to eq("username" => member.username)
    expect(events.second).to have_attributes(ip_address: "127.0.0.1", metadata: { "method" => "password" })
    expect(events.second.user_agent.size).to eq(SecurityEvent::USER_AGENT_MAX)
    expect(events.to_json).not_to include("wrong-password-1", "password12345", "a-new-password-22", key_token)
  end

  it "shows a person their own events, paged" do
    SecurityEvent.record(SecurityEvent::SIGN_IN, user: member, method: "password")
    SecurityEvent.record(SecurityEvent::SIGN_OUT, user: member)
    SecurityEvent.record(SecurityEvent::SIGN_IN, user: admin)

    get "/api/v1/account/security-events", params: { per_page: 1 }, headers: auth_headers(member)
    expect(response).to have_http_status(:ok)
    body = response.parsed_body
    expect(body["meta"]).to eq("page" => 1, "per_page" => 1, "total" => 2)
    expect(body["security_events"].sole).to include(
      "kind" => "sign_out", "user" => { "id" => member.key, "username" => member.username }, "organization_id" => nil
    )
    expect(body["security_events"].sole["id"]).to start_with("sev_")
  end

  it "shows an org's owners and admins its events and its members', and nobody else" do
    other = create(:organization, name: "Shipyard")
    outsider = create(:user, username: "shipyard_admin")
    create(:membership, user: outsider, organization: other, role: Membership::ROLE_ADMIN)
    SecurityEvent.record(SecurityEvent::SIGN_IN, user: member)
    SecurityEvent.record(SecurityEvent::ROLE_CHANGED, user: member, organization: org, from: "member", to: "admin")
    SecurityEvent.record(SecurityEvent::SIGN_IN, user: outsider)
    SecurityEvent.record(SecurityEvent::OWNER_CHANGED, user: outsider, organization: other)

    get "/api/v1/orgs/#{org.key}/security-events", headers: auth_headers(admin)
    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["security_events"].map { |e| e["kind"] }).to eq(%w[role_changed sign_in])
    get "/api/v1/orgs/#{org.key}/security-events", params: { kind: "role_changed" }, headers: auth_headers(admin)
    expect(response.parsed_body["meta"]["total"]).to eq(1)

    get "/api/v1/orgs/#{org.key}/security-events", headers: auth_headers(member)
    expect(response).to have_http_status(:forbidden)
    get "/api/v1/orgs/#{org.key}/security-events", headers: auth_headers(outsider)
    expect(response).to have_http_status(:not_found)
  end

  it "deletes events older than the retention" do
    old = SecurityEvent.record(SecurityEvent::SIGN_IN, user: member)
    old.update_column(:created_at, (SecurityEvent::RETENTION + 1.day).ago)
    kept = SecurityEvent.record(SecurityEvent::SIGN_IN, user: member)

    SecurityEventPruneJob.perform_now
    expect(SecurityEvent.pluck(:id)).to eq([kept.id])
  end
end
