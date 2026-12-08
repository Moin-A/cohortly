# frozen_string_literal: true

module Cloudflare
  module Realtime
    module Result
      # One audio or video stream in a session, as Cloudflare describes it.
      # mid is its slot in the SDP; session_id (on pulled tracks) is the
      # session it was pulled from; location and status come from show.
      Track = Data.define(:mid, :track_name, :session_id, :location, :status) do
        def self.from(json)
          new(mid: json["mid"], track_name: json["trackName"], session_id: json["sessionId"],
              location: json["location"], status: json["status"])
        end

        def active? = status == "active"
      end
    end
  end
end
