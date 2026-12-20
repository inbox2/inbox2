module Api
  module V1
    # POST /api/v1/cable-tickets: a single-use ticket for the WebSocket, so no
    # session token or API key travels in its URL (CableTicket, C5).
    class CableTicketsController < BaseController
      # Opening the socket is a read: a read-only key may ask for a ticket.
      skip_before_action :enforce_api_key_scope!

      def create
        render json: { ticket: CableTicket.issue(current_user), expires_in: CableTicket::TTL.to_i }, status: :created
      end
    end
  end
end
