# How a client opens the socket (C5: no credential in the URL).
#
#   Web app:   nothing to do. The browser sends the HttpOnly session cookie on
#              the handshake.
#   Any other client (desktop, CLI, mobile):
#     1. POST /api/v1/cable-tickets with its usual Authorization: Bearer header.
#        Answer: 201 { "ticket": "<opaque>", "expires_in": 60 }.
#     2. Open the WebSocket to /cable with TWO subprotocols, in this order:
#          Sec-WebSocket-Protocol: actioncable-v1-json, inbox2-ticket.<ticket>
#        The server answers with actioncable-v1-json.
#     A ticket works once and for 60 seconds: ask for a new one before every
#     connect and every reconnect. A ticket in the URL is refused.
#
# Legacy: ?token=<session token or ink_ key> in the URL still works while
# LEGACY_QUERY_TOKEN is true, for desktop and CLI builds already installed.
# Each use logs one line. Remove it one release after the clients send tickets.
module ApplicationCable
  class Connection < ActionCable::Connection::Base
    LEGACY_QUERY_TOKEN = true

    identified_by :current_user

    def connect
      self.current_user = find_verified_user
    end

    private

    def find_verified_user
      # A ticket, when offered, is the only credential looked at.
      if (ticket = subprotocol_ticket)
        return CableTicket.claim(ticket) || reject_unauthorized_connection
      end

      token = request.cookies[ApplicationController::SESSION_COOKIE.to_s]
      if LEGACY_QUERY_TOKEN && (query_token = request.params[:token].presence)
        logger.info("[cable] legacy query token used")
        token = query_token
      end

      session = Session.find_by_token(token)
      # A session still waiting for its second factor opens no socket (C14).
      return session.user if session&.active? && !session.second_factor_pending?

      # A personal API key (ink_…) for standalone clients, legacy path only:
      # the cookie never holds one. Mirrors ApplicationController#authenticate_user.
      ApiKey.authenticate(token)&.user || reject_unauthorized_connection
    end

    def subprotocol_ticket
      request.headers["Sec-WebSocket-Protocol"].to_s.split(",").map(&:strip)
        .find { |value| value.start_with?(CableTicket::PROTOCOL_PREFIX) }
        &.delete_prefix(CableTicket::PROTOCOL_PREFIX)
    end
  end
end
