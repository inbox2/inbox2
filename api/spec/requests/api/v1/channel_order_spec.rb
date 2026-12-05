require "rails_helper"

RSpec.describe "account/channel-order", type: :request do
  let(:user) { create(:user) }
  let(:json) { response.parsed_body }

  it "is empty until the person arranges their channels" do
    get "/api/v1/account/channel-order", headers: auth_headers(user)

    expect(response).to have_http_status(:ok)
    expect(json["channel_order"]).to eq([])
  end

  it "saves the order and returns it, without repeats" do
    put "/api/v1/account/channel-order", params: { channel_order: %w[dom_orchard mira@orchard.test dom_orchard] },
                                         headers: auth_headers(user), as: :json

    expect(response).to have_http_status(:ok)
    expect(json["channel_order"]).to eq(%w[dom_orchard mira@orchard.test])

    get "/api/v1/account/channel-order", headers: auth_headers(user)
    expect(json["channel_order"]).to eq(%w[dom_orchard mira@orchard.test])
  end

  it "keeps one person's order from another" do
    put "/api/v1/account/channel-order", params: { channel_order: %w[dom_orchard] }, headers: auth_headers(user), as: :json

    get "/api/v1/account/channel-order", headers: auth_headers(create(:user))
    expect(json["channel_order"]).to eq([])
  end

  it "rejects a missing list, an id that is too long and a list that is too long" do
    put "/api/v1/account/channel-order", params: {}, headers: auth_headers(user), as: :json
    expect(response).to have_http_status(:unprocessable_content)

    put "/api/v1/account/channel-order", params: { channel_order: ["a" * 321] }, headers: auth_headers(user), as: :json
    expect(response).to have_http_status(:unprocessable_content)

    put "/api/v1/account/channel-order", params: { channel_order: (1..201).map { |i| "dom_#{i}" } },
                                         headers: auth_headers(user), as: :json
    expect(response).to have_http_status(:unprocessable_content)
    expect(user.reload.channel_order).to eq([])
  end

  it "requires a session" do
    get "/api/v1/account/channel-order"
    expect(response).to have_http_status(:unauthorized)
  end
end
