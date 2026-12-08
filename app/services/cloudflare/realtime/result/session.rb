# frozen_string_literal: true

module Cloudflare
  module Realtime
    module Result
      # Cloudflare's answer about a session: its id (from create), and its
      # tracks (from show).
      #
      #   create: { "sessionId": "…" }
      #   show:   { "tracks": [{ "location": "local", "trackName": "video", "mid": "1", "status": "active" }], … }
      Session = Data.define(:session_id, :tracks) do
        # show's answer has no sessionId, so Api::Session#show passes the id it asked about.
        def self.from(body, session_id: nil)
          new(
            session_id: body["sessionId"] || session_id,
            tracks: Array(body["tracks"]).map { |t| Track.from(t) },
          )
        end

        # True while every track this session pushed is still active, i.e. the
        # teacher is still on air.
        def publishing?
          local = tracks.select { |t| t.location == "local" }
          local.any? && local.all?(&:active?)
        end
      end
    end
  end
end
