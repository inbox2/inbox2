module Api
  module V1
    # The second factor of the signed-in person (C14): what they have, whether
    # this session has shown it, showing it, and new recovery codes. Setting a
    # factor up is totp#enroll + totp#verify, or the passkey registration.
    class SecondFactorController < BaseController
      # Wrong codes one person may send in WRONG_CODE_WINDOW, from any address
      # and over any number of pending sessions.
      WRONG_CODE_LIMIT = 10
      WRONG_CODE_WINDOW = 15.minutes

      # GET /api/v1/auth/second-factor
      def show
        render json: { second_factor: second_factor_state }
      end

      # POST /api/v1/auth/second-factor/verify { code } or { recovery_code }
      # The bearer is the pending session from auth#login (`second_factor_token`).
      # From here on that same token is a full session. A passkey is shown
      # through webauthn#authenticate instead, which signs in on its own.
      def verify
        # ponytail: read-then-write counter, two requests at once can count as
        # one. Move it to an atomic increment if codes are ever guessed in parallel.
        wrong_key = "second-factor-wrong:#{current_user.id}"
        wrong = Rails.cache.read(wrong_key).to_i
        if wrong >= WRONG_CODE_LIMIT
          return render json: ErrorSerializer.serialize("Too many wrong codes. Try again in a few minutes.", status: 429), status: :too_many_requests
        end

        passed, method =
          if params[:recovery_code].present?
            [current_user.consume_recovery_code!(params[:recovery_code]), "recovery_code"]
          else
            [current_user.verify_totp(params[:code]), User::SECOND_FACTOR_TOTP]
          end
        unless passed
          Rails.cache.write(wrong_key, wrong + 1, expires_in: WRONG_CODE_WINDOW)
          security_event(SecurityEvent::SECOND_FACTOR_FAILED, method: method)
          return render json: ErrorSerializer.serialize("Invalid code", status: 422), status: :unprocessable_content
        end

        # An API key has no session to mark; the code was right all the same.
        if current_session
          first_pass = !current_session.second_factor_passed?
          current_session.pass_second_factor!
          set_session_cookie(bearer_token.presence || cookies[SESSION_COOKIE])
          if first_pass # the sign-in is complete only now
            current_user.update_column(:last_sign_in_at, Time.current)
            security_event(SecurityEvent::SIGN_IN, method: "password")
          end
        end
        security_event(SecurityEvent::SECOND_FACTOR_VERIFIED, method: method)
        render json: { user: UserSerializer.new(current_user).to_h, second_factor: second_factor_state }
      end

      # POST /api/v1/auth/second-factor/recovery-codes: a new set, shown once.
      # The old codes stop working.
      def recovery_codes
        unless current_user.second_factor_enrolled?
          return render json: ErrorSerializer.serialize("Set up a second factor first", status: 422), status: :unprocessable_content
        end

        render json: { recovery_codes: current_user.generate_recovery_codes! }
      end
    end
  end
end
