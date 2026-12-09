# frozen_string_literal: true

module ApplicationCable
  # One browser's WebSocket (/cable?ticket=...). The ticket (CableTicket) says
  # who it is; without a valid one the connection is refused.
  class Connection < ActionCable::Connection::Base
    identified_by :current_user

    def connect
      self.current_user = CableTicket.user_for(request.params[:ticket]) || reject_unauthorized_connection
    end
  end
end
