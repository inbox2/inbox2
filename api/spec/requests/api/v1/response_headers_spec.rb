require "rails_helper"

# C15: what the API puts on its answers.
RSpec.describe "Response headers", type: :request do
  let(:user) { create(:user) }

  it "an authenticated JSON response is not stored, sniffed, framed or sent as a referrer" do
    get "/api/v1/account", headers: auth_headers(user)

    expect(response).to have_http_status(:ok)
    expect(response.headers["Cache-Control"]).to eq("no-store")
    expect(response.headers["X-Content-Type-Options"]).to eq("nosniff")
    expect(response.headers["Referrer-Policy"]).to eq("no-referrer")
    expect(response.headers["Content-Security-Policy"]).to eq("default-src 'none'; frame-ancestors 'none'")
  end

  it "an action that chose its own caching keeps it" do
    get "/api/v1/account/avatar/not-a-token"
    expect(response.headers["Cache-Control"].to_s).not_to include("no-store")

    get "/.well-known/mta-sts.txt", headers: { "Host" => "mta-sts.#{create(:domain).name}" }
    expect(response.headers["Cache-Control"].to_s).not_to include("no-store")
  end

  it "an error answer to a signed-in person is not stored either" do
    get "/api/v1/orgs/org_missing/conversations", headers: auth_headers(user)
    expect(response.headers["Cache-Control"]).to eq("no-store")
  end
end
