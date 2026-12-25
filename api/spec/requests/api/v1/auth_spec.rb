require "rails_helper"

RSpec.describe "Api::V1::Auth", type: :request do
  # Spec 2.1.1, A1.1 — Signup
  describe "POST /api/v1/auth/signup" do
    let(:valid_params) { { username: "testuser", password: "password12345", password_confirmation: "password12345", billing_email: "test@external.com" } }

    context "positive" do
      it "creates an account and returns a session token" do
        post "/api/v1/auth/signup", params: valid_params
        expect(response).to have_http_status(:created)
        body = response.parsed_body
        expect(body["user"]["username"]).to eq("testuser")
        expect(body["user"]["id"]).to start_with("usr_")
        expect(body["token"]).to be_present
        # E5: no internal numeric ID exposed
        expect(body["user"]).not_to have_key("internal_id")
      end
    end

    context "negative" do
      it "refuses a contact address that is not an address, and makes no account" do
        expect do
          post "/api/v1/auth/signup", params: valid_params.merge(billing_email: "nope")
        end.not_to change(User, :count)
        expect(response).to have_http_status(:unprocessable_content)
      end

      it "rejects duplicate username" do
        create(:user, username: "testuser")
        post "/api/v1/auth/signup", params: valid_params
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.parsed_body["errors"]).to be_present
      end

      it "rejects short username" do
        post "/api/v1/auth/signup", params: valid_params.merge(username: "ab")
        expect(response).to have_http_status(:unprocessable_content)
      end

      it "rejects invalid username characters" do
        post "/api/v1/auth/signup", params: valid_params.merge(username: "test user!")
        expect(response).to have_http_status(:unprocessable_content)
      end

      it "rejects mismatched passwords" do
        post "/api/v1/auth/signup", params: valid_params.merge(password_confirmation: "wrong")
        expect(response).to have_http_status(:unprocessable_content)
      end
    end

    context "bot check on a sign-up without an invite" do
      it "creates nothing when the check fails" do
        allow(TurnstileVerifier).to receive(:verify).and_return(false)
        expect { post "/api/v1/auth/signup", params: valid_params }.not_to change(User, :count)
        expect(response).to have_http_status(:unprocessable_content)
      end

      it "passes the token from the form to the check" do
        allow(TurnstileVerifier).to receive(:verify).and_return(true)
        post "/api/v1/auth/signup", params: valid_params.merge(turnstile_token: "tok")
        expect(response).to have_http_status(:created)
        expect(TurnstileVerifier).to have_received(:verify).with("tok", remote_ip: anything)
      end
    end

    context "when INVITE_ENABLED (invite-only)" do
      around do |ex|
        orig = ENV["INVITE_ENABLED"]
        ENV["INVITE_ENABLED"] = "true"
        ex.run
        ENV["INVITE_ENABLED"] = orig
      end

      it "rejects signup without a valid invite token" do
        expect {
          post "/api/v1/auth/signup", params: valid_params
        }.not_to change(User, :count)
        expect(response).to have_http_status(:unprocessable_content)
        expect(response.parsed_body["errors"].to_s).to match(/invite-only/i)
      end

      it "creates the account from a redeemable invite and marks the waitlist registered" do
        signup = create(:waitlist_signup, :invited, email: "invited@example.com")

        post "/api/v1/auth/signup", params: valid_params.merge(invite_token: signup.invite_token)

        expect(response).to have_http_status(:created)
        user = User.find_by(username: "testuser")
        # billing_email is taken from the waitlist row, not the request
        expect(user.billing_email).to eq("invited@example.com")
        # …and so is the name they gave on the waitlist
        expect(user.display_name).to eq(signup.name)
        expect(response.parsed_body["user"]["display_name"]).to eq(signup.name)
        expect(signup.reload.status).to eq(WaitlistSignup::STATUS_REGISTERED)
        expect(signup.user).to eq(user)
      end
    end
  end

  # Spec 2.1.3, A1.2 — Login
  describe "POST /api/v1/auth/login" do
    let!(:user) { create(:user, username: "loginuser", password: "secret-123456") }

    context "positive" do
      it "returns a session token on valid credentials" do
        post "/api/v1/auth/login", params: { username: "loginuser", password: "secret-123456" }
        expect(response).to have_http_status(:ok)
        body = response.parsed_body
        expect(body["token"]).to be_present
        expect(body["user"]["id"]).to start_with("usr_")
      end

      it "also sets the HttpOnly session cookie (web SPA auth)" do
        post "/api/v1/auth/login", params: { username: "loginuser", password: "secret-123456" }
        set_cookie = response.headers["Set-Cookie"]
        expect(set_cookie).to include("inbox2_session=")
        expect(set_cookie).to match(/httponly/i)
        expect(set_cookie).to match(/samesite=lax/i)
      end

      it "authenticates a subsequent request via the cookie alone (no Authorization header)" do
        post "/api/v1/auth/login", params: { username: "loginuser", password: "secret-123456" }
        # Browser carries the cookie back; rack-test threads response cookies into
        # the next request's jar automatically.
        get "/api/v1/account"
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body["account"]["username"]).to eq("loginuser")
      end
    end

    context "negative" do
      it "rejects wrong password" do
        post "/api/v1/auth/login", params: { username: "loginuser", password: "wrong" }
        expect(response).to have_http_status(:unauthorized)
      end

      it "rejects nonexistent user" do
        post "/api/v1/auth/login", params: { username: "noone", password: "secret-123456" }
        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  # Spec 2.1.3, A1.3 — Logout
  describe "POST /api/v1/auth/logout" do
    let(:user) { create(:user) }

    it "destroys the session" do
      headers = auth_headers(user)
      expect { post "/api/v1/auth/logout", headers: headers }.to change(Session, :count).by(-1)
      expect(response).to have_http_status(:no_content)
    end

    # C4: signing out on a linked device ends that device's key.
    it "revokes the device-link key that signed the request" do
      device = user.api_keys.create!(name: "phone", scopes: ApiKey::SCOPES, device_platform: "ios")
      post "/api/v1/auth/logout", headers: { "Authorization" => "Bearer #{device.raw_token}" }
      expect(response).to have_http_status(:no_content)
      expect(ApiKey.exists?(device.id)).to be(false)
    end

    it "keeps a personal API key that is not a linked device" do
      key = user.api_keys.create!(name: "script", scopes: ApiKey::SCOPES)
      post "/api/v1/auth/logout", headers: { "Authorization" => "Bearer #{key.raw_token}" }
      expect(ApiKey.exists?(key.id)).to be(true)
    end
  end

  # C3: a write that authenticates by the session cookie must come from a web
  # origin on the CORS list. SameSite=Lax alone lets any same-site host through.
  describe "Origin check on cookie-authenticated writes" do
    let!(:user) { create(:user, username: "cookieuser", password: "secret-123456") }
    let(:app_origin) { Rails.configuration.x.allowed_origins.first }

    before { post "/api/v1/auth/login", params: { username: "cookieuser", password: "secret-123456" } }

    it "refuses a cookie POST from a foreign origin" do
      expect { post "/api/v1/auth/logout", headers: { "Origin" => "https://visit.lantern.example" } }
        .not_to change(Session, :count)
      expect(response).to have_http_status(:forbidden)
      expect(response.parsed_body["errors"].first["message"]).to eq("Forbidden")
    end

    it "refuses a cookie POST with no Origin and no Referer" do
      post "/api/v1/auth/logout"
      expect(response).to have_http_status(:forbidden)
    end

    it "accepts a cookie POST from the app origin, or with the app as Referer" do
      put "/api/v1/account/password", params: { current_password: "wrong", password: "x" },
                                      headers: { "Referer" => "#{app_origin}/settings" }
      expect(response).to have_http_status(:unprocessable_content)

      post "/api/v1/auth/logout", headers: { "Origin" => app_origin }
      expect(response).to have_http_status(:no_content)
    end

    it "leaves a bearer POST without Origin alone, cookie or not" do
      post "/api/v1/auth/logout", headers: auth_headers(user)
      expect(response).to have_http_status(:no_content)
    end

    it "leaves a login alone, stale cookie or not: it asks for no session" do
      post "/api/v1/auth/login", params: { username: "cookieuser", password: "secret-123456" },
                                 headers: { "Origin" => "https://visit.lantern.example" }
      expect(response).to have_http_status(:ok)
    end
  end

  # Spec 2.1.3, A1.4 — Password reset request
  describe "POST /api/v1/auth/password/reset-request" do
    it "always returns accepted (prevents enumeration)" do
      post "/api/v1/auth/password/reset-request", params: { email: "nonexistent@example.com" }
      expect(response).to have_http_status(:accepted)
    end

    it "generates a reset token for valid billing email" do
      user = create(:user, billing_email: "owner@external.com")
      post "/api/v1/auth/password/reset-request", params: { email: "owner@external.com" }
      expect(response).to have_http_status(:accepted)
      allow(MessyClient).to receive(:new).and_return(instance_double(MessyClient, trigger: true))
      perform_enqueued_jobs
      # C7: only the digest is stored, the clear column stays empty.
      expect(user.reload).to have_attributes(reset_token: nil, reset_token_digest: be_present)
    end

    # C6: job arguments are stored in the queue table and logged.
    it "keeps the reset token out of the job's arguments and mails the link from the job" do
      user = create(:user, billing_email: "owner@external.com")
      post "/api/v1/auth/password/reset-request", params: { email: "owner@external.com" }

      expect(enqueued_jobs.size).to eq(1)
      expect(enqueued_jobs.first["arguments"]).to eq([user.id])

      # The job makes the token: the mail has it, the database has its digest.
      messy = instance_double(MessyClient)
      allow(MessyClient).to receive(:new).and_return(messy)
      mailed = nil
      expect(messy).to receive(:trigger).with(hash_including(to: "owner@external.com")) { |args| mailed = args[:data][:token] }
      perform_enqueued_jobs
      expect(mailed).to be_present
      expect(User.find_by_reset_token(mailed)).to eq(user)
      expect(User.connection.select_value("SELECT row_to_json(users)::text FROM users WHERE id = #{user.id}")).not_to include(mailed)
    end

    it "does not log the arguments of the jobs that carry mail, links or a password" do
      expect([MessyTriggerJob, ImapImportJob, MobilePushDeliveryJob].map(&:log_arguments)).to all(be(false))
    end
  end

  # C6: mail content and invite links stay out of the request log.
  it "filters mail and secret params from the log" do
    filter = ActiveSupport::ParameterFilter.new(Rails.application.config.filter_parameters)
    params = { "body" => "x", "body_html" => "x", "body_text" => "x", "subject" => "x", "snippet" => "x",
               "sender" => "x", "content_state" => { "a" => "x" }, "token" => "x", "invite_token" => "x",
               "invite_id" => "x", "text" => "x", "html" => "x", "raw_b64" => "x", "password" => "x" }
    expect(filter.filter(params).values.uniq).to eq(["[FILTERED]"])
    expect(filter.filter("context" => "kept", "folder" => "kept").values).to eq(%w[kept kept])
  end

  # Spec 2.1.3, A1.5 — Password reset
  describe "POST /api/v1/auth/password/reset" do
    let(:user) { create(:user, billing_email: "owner@external.com") }

    context "positive" do
      it "resets password with valid token" do
        token = user.generate_reset_token!
        post "/api/v1/auth/password/reset", params: { token: token, password: "newpassword123" }
        expect(response).to have_http_status(:ok)
        expect(user.reload.authenticate("newpassword123")).to be_truthy
        expect(user.reset_token).to be_nil
      end

      it "destroys all sessions on reset" do
        create(:session, user: user)
        create(:session, user: user)
        token = user.generate_reset_token!
        expect { post "/api/v1/auth/password/reset", params: { token: token, password: "newpassword123" } }
          .to change { user.sessions.count }.to(0)
      end

      # C4: a reset also signs out the linked devices and scripts.
      it "revokes the user's API keys on reset" do
        user.api_keys.create!(name: "phone", device_platform: "ios")
        token = user.generate_reset_token!
        expect { post "/api/v1/auth/password/reset", params: { token: token, password: "newpassword123" } }
          .to change { user.api_keys.count }.to(0)
      end
    end

    context "negative" do
      it "rejects invalid token" do
        post "/api/v1/auth/password/reset", params: { token: "bogus", password: "newpassword123" }
        expect(response).to have_http_status(:unprocessable_content)
      end

      it "rejects expired token" do
        user.update!(reset_token: SecureRandom.hex(32), reset_token_expires_at: 1.hour.ago)
        post "/api/v1/auth/password/reset", params: { token: user.reset_token, password: "newpassword123" }
        expect(response).to have_http_status(:unprocessable_content)
      end
    end
  end

  # Spec 2.1.4, A1.6 — List sessions
  describe "GET /api/v1/auth/sessions" do
    let(:user) { create(:user) }

    context "positive" do
      it "lists active sessions" do
        headers = auth_headers(user)
        get "/api/v1/auth/sessions", headers: headers
        expect(response).to have_http_status(:ok)
        expect(response.parsed_body["sessions"]).to be_an(Array)
      end
    end

    context "negative — unauthorized" do
      it "rejects unauthenticated request" do
        get "/api/v1/auth/sessions"
        expect(response).to have_http_status(:unauthorized)
      end
    end
  end

  # Spec 2.1.4, A1.7 — Sign out all sessions
  describe "DELETE /api/v1/auth/sessions" do
    let(:user) { create(:user) }

    it "destroys all other sessions" do
      # Create extra sessions
      create(:session, user: user)
      create(:session, user: user)
      headers = auth_headers(user)

      expect { delete "/api/v1/auth/sessions", headers: headers }.to change(Session, :count).by(-2)
      expect(response).to have_http_status(:no_content)
    end
  end
end
