# frozen_string_literal: true

module Api
  #   POST /api/cable_ticket   a ticket for connecting to /cable?ticket=...
  #
  # The WebSocket can't carry the access token, so the React app swaps it for
  # a short-lived ticket here first (CableTicket).
  class CableTicketsController < BaseController
    before_action :authenticate_user!

    def create
      render json: { ticket: CableTicket.issue(current_user), expires_in: Globals::CABLE_TICKET_TTL.to_i },
             status: :created
    end
  end
end
