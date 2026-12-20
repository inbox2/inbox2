require "rails_helper"

RSpec.describe ApplicationCable::Connection, type: :channel do
  let(:user) { create(:user, username: "cableuser") }

  it "connects with a valid session token" do
    session = user.sessions.create!(ip_address: "127.0.0.1", user_agent: "RSpec", last_active_at: Time.current)
    connect params: { token: session.raw_token }
    expect(connection.current_user).to eq(user)
  end

  it "connects with a personal API key (ink_…) for standalone clients" do
    key = user.api_keys.create!(name: "Desktop")
    connect params: { token: key.raw_token }
    expect(connection.current_user).to eq(user)
  end

  it "rejects an unknown token" do
    expect { connect params: { token: "ink_deadbeefdeadbeef" } }.to have_rejected_connection
  end

  it "rejects when no token is supplied" do
    expect { connect }.to have_rejected_connection
  end

  # C5: a single-use ticket in the Sec-WebSocket-Protocol header, never in the URL.
  describe "tickets" do
    include ActiveSupport::Testing::TimeHelpers

    before { allow(Rails).to receive(:cache).and_return(ActiveSupport::Cache::MemoryStore.new) }

    def protocols(ticket) = { "Sec-WebSocket-Protocol" => "actioncable-v1-json, #{CableTicket::PROTOCOL_PREFIX}#{ticket}" }

    it "connects once and not twice" do
      ticket = CableTicket.issue(user)

      connect headers: protocols(ticket)
      expect(connection.current_user).to eq(user)
      expect { connect headers: protocols(ticket) }.to have_rejected_connection
    end

    it "refuses an expired ticket" do
      ticket = CableTicket.issue(user)

      travel_to((CableTicket::TTL + 1.second).from_now) do
        expect { connect headers: protocols(ticket) }.to have_rejected_connection
      end
    end

    it "refuses a ticket in the URL" do
      ticket = CableTicket.issue(user)

      expect { connect params: { ticket: ticket } }.to have_rejected_connection
      expect { connect params: { token: ticket } }.to have_rejected_connection
      expect { connect "/cable?#{CableTicket::PROTOCOL_PREFIX}#{ticket}" }.to have_rejected_connection
    end

    it "a bad ticket is refused even next to a valid cookie-less legacy token" do
      key = user.api_keys.create!(name: "Desktop")
      expect { connect params: { token: key.raw_token }, headers: protocols("made-up") }.to have_rejected_connection
    end
  end
end
