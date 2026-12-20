require "rails_helper"

# C10 and 1.3.2: per-account login limit, password length, invite expiry, and
# one redemption per reset token.
RSpec.describe "Auth hardening", type: :request do
  include ActiveSupport::Testing::TimeHelpers

  describe "the per-account login limit" do
    around do |example|
      Rack::Attack.cache.store = ActiveSupport::Cache::MemoryStore.new
      example.run
    ensure
      Rack::Attack.cache.store = Rails.cache
    end

    # Each try from its own address, so the per-address limit never trips.
    def tries(username, count: 11)
      Array.new(count) do |i|
        post "/api/v1/auth/login", params: { username: username.call(i), password: "not-the-password" },
          headers: { "REMOTE_ADDR" => "203.0.113.#{i + 1}" }, as: :json
        [ response.status, response.body ]
      end
    end

    it "stops the 11th try for one account, however the name is typed, with the same answer for no account" do
      create(:user, username: "orchard")
      real = tries(->(i) { i.even? ? "orchard" : " ORCHARD " })
      ghost = tries(->(_) { "nobody-here" })

      expect(real.first(10).map(&:first).uniq).to eq([ 401 ])
      expect(real.last.first).to eq(429)
      expect(ghost).to eq(real.map { |status, body| [ status, body ] })
    end

    it "does not count another account's tries" do
      tries(->(_) { "orchard" }, count: 10)
      post "/api/v1/auth/login", params: { username: "shipyard", password: "x" }, headers: { "REMOTE_ADDR" => "203.0.113.99" }, as: :json
      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "password length" do
    let(:user) { create(:user, billing_email: "pat@lantern.test") }

    it "refuses 11 characters and takes 12 at signup, reset and change" do
      post "/api/v1/auth/signup", params: { username: "elevenchars", password: "a" * 11 }
      expect(response).to have_http_status(:unprocessable_content)
      expect(response.parsed_body["errors"].to_s).to include("Password is too short (minimum is 12 characters)")
      post "/api/v1/auth/signup", params: { username: "twelvechars", password: "a" * 12 }
      expect(response).to have_http_status(:created)

      token = user.generate_reset_token!
      post "/api/v1/auth/password/reset", params: { token: token, password: "b" * 11 }
      expect(response).to have_http_status(:unprocessable_content)
      # The refused password did not use the token up.
      post "/api/v1/auth/password/reset", params: { token: token, password: "b" * 12 }
      expect(response).to have_http_status(:ok)

      headers = auth_headers(user)
      put "/api/v1/account/password", params: { current_password: "b" * 12, password: "c" * 11 }, headers: headers
      expect(response).to have_http_status(:unprocessable_content)
      put "/api/v1/account/password", params: { current_password: "b" * 12, password: "c" * 12 }, headers: headers
      expect(response).to have_http_status(:no_content)
    end

    it "keeps a shorter password from before the rule working" do
      old = build(:user, username: "oldtimer", password: "eightchr")
      old.save!(validate: false)

      post "/api/v1/auth/login", params: { username: "oldtimer", password: "eightchr" }
      expect(response).to have_http_status(:ok)
      expect(User.find(old.id).update(display_name: "Still here")).to be(true)
    end
  end

  describe "a reset token" do
    it "works once: the second redemption fails and changes nothing" do
      user = create(:user)
      token = user.generate_reset_token!

      post "/api/v1/auth/password/reset", params: { token: token, password: "first-password-1" }
      expect(response).to have_http_status(:ok)
      post "/api/v1/auth/password/reset", params: { token: token, password: "second-password-2" }
      expect(response).to have_http_status(:unprocessable_content)

      expect(user.reload.authenticate("first-password-1")).to be_truthy
    end

    it "is not found by a blank token" do
      create(:user) # reset_token is nil
      post "/api/v1/auth/password/reset", params: { token: "", password: "first-password-1" }
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  describe "invite expiry" do
    it "a member invite stops working after 14 days, and a resend starts a new term" do
      membership = create(:membership, status: Membership::STATUS_INVITED)
      token = membership.mint_invite_token!
      expect(Membership.find_by_invite_token(token)).to eq(membership)

      travel_to(15.days.from_now) do
        expect(Membership.find_by_invite_token(token)).to be_nil
        post "/api/v1/members/accept-invite", params: { invite_id: token, username: "latecomer", password: "a-long-password-8" }
        expect(response).to have_http_status(:not_found)

        expect(Membership.find_by_invite_token(membership.mint_invite_token!)).to eq(membership)
      end
    end

    it "a waitlist invite stops working after 14 days" do
      signup = create(:waitlist_signup, :invited)
      expect(WaitlistSignup.find_redeemable_by_token(signup.invite_token)).to eq(signup)

      travel_to(15.days.from_now) do
        expect(WaitlistSignup.find_redeemable_by_token(signup.invite_token)).to be_nil
      end
    end
  end

  describe "a device-link code" do
    it "is claimed once: a second claim of the same row gets nothing" do
      request = create(:user).device_link_requests.create!(
        code_challenge: "challenge", redirect_uri: "http://127.0.0.1:53117/cb", device_name: "Laptop",
        platform: DeviceLinkRequest::PLATFORM_DESKTOP
      )
      stale = DeviceLinkRequest.find(request.id) # what a simultaneous request loaded

      expect(request.claim!).to be(true)
      expect(stale.claim!).to be(false)
    end
  end
end
