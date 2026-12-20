require "rails_helper"

RSpec.describe "Api::V1::CableTickets", type: :request do
  let(:user) { create(:user) }

  before { allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new) }

  it "gives a signed-in person a ticket that names them, once" do
    post "/api/v1/cable-tickets", headers: auth_headers(user)

    expect(response).to have_http_status(:created)
    expect(response.parsed_body["expires_in"]).to eq(60)
    ticket = response.parsed_body["ticket"]
    expect(CableTicket.claim(ticket)).to eq(user)
    expect(CableTicket.claim(ticket)).to be_nil
  end

  it "gives a read-only API key a ticket" do
    key = user.api_keys.create!(name: "Reader", scopes: [ ApiKey::SCOPE_READ ])
    post "/api/v1/cable-tickets", headers: { "Authorization" => "Bearer #{key.raw_token}" }
    expect(response).to have_http_status(:created)
  end

  it "refuses a request without a sign-in" do
    post "/api/v1/cable-tickets"
    expect(response).to have_http_status(:unauthorized)
  end
end
