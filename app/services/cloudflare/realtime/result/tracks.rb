# frozen_string_literal: true

module Cloudflare
  module Realtime
    module Result
      # Cloudflare's answer to pushing, pulling or closing tracks: the tracks,
      # and when there is one, the SDP for the browser.
      #
      #   push:  sdp is an "answer" for the teacher's browser
      #   pull:  sdp is an "offer" for the student's browser, and
      #          requires_renegotiation is true
      #   close: no sdp
      Tracks = Data.define(:tracks, :sdp, :sdp_type, :requires_renegotiation) do
        def self.from(body)
          new(
            tracks: Array(body["tracks"]).map { |t| Track.from(t) },
            sdp: body.dig("sessionDescription", "sdp"),
            sdp_type: body.dig("sessionDescription", "type"), # "offer", "answer", or nil
            requires_renegotiation: body["requiresImmediateRenegotiation"] == true,
          )
        end

        alias_method :requires_renegotiation?, :requires_renegotiation
      end
    end
  end
end
