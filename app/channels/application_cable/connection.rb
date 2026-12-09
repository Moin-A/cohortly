# frozen_string_literal: true

module ApplicationCable
  # One browser's WebSocket (/cable). It signs in with the same access token
  # as the API (AccessToken), sent as subprotocols because a WebSocket can't
  # carry "Authorization":
  #
  #   Sec-WebSocket-Protocol: actioncable-v1-json, bearer, <access token>
  #
  # Action Cable answers with actioncable-v1-json, so the token is never
  # echoed back. Without a valid token the connection is refused.
  class Connection < ActionCable::Connection::Base
    identified_by :current_user

    def connect
      self.current_user = user_from_access_token || reject_unauthorized_connection
    end

    private

    def user_from_access_token
      payload = AccessToken.decode(bearer_token) if bearer_token
      payload && User.find_by(id: payload["sub"])
    end

    # The value after "bearer" in the offered subprotocols.
    def bearer_token
      protocols = request.headers["Sec-WebSocket-Protocol"].to_s.split(",").map(&:strip)
      position = protocols.index(Globals::CABLE_BEARER_PROTOCOL)
      position && protocols[position + 1].presence
    end
  end
end
