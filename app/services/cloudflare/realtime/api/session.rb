# frozen_string_literal: true

module Cloudflare
  module Realtime
    module Api
      # Cloudflare Realtime sessions. A session is one browser's WebRTC
      # connection to Cloudflare; tracks (audio, video) flow inside it.
      #
      # The teacher pushes their tracks into their own session. Each student
      # gets a session that pulls the teacher's tracks; Cloudflare then offers,
      # so the student's browser answers and Rails passes the answer back
      # (renegotiate). close_tracks cuts a session off.
      class Session < Base
        # A new, empty session.
        def create
          Result::Session.from(post("/sessions/new"))
        end

        # The session's tracks, e.g. to see whether the teacher is still publishing.
        def show(session_id)
          Result::Session.from(get("/sessions/#{session_id}"), session_id: session_id)
        end

        # The teacher's browser offers its tracks (tracks: [{mid:, track_name:}]).
        # The result's sdp is the answer for the browser.
        def push_tracks(session_id, offer_sdp:, tracks:)
          Result::Tracks.from(post("/sessions/#{session_id}/tracks/new",
            sessionDescription: { type: "offer", sdp: offer_sdp },
            tracks: tracks.map { |t| { location: "local", mid: t.fetch(:mid), trackName: t.fetch(:track_name) } }))
        end

        # Pulls track_names from the publisher's session into session_id. The
        # result's sdp is an offer for the student's browser; when
        # requires_renegotiation? is true, send the browser's answer back
        # with #renegotiate.
        def pull_tracks(session_id, from_session_id:, track_names:)
          Result::Tracks.from(post("/sessions/#{session_id}/tracks/new",
            tracks: track_names.map { |name| { location: "remote", sessionId: from_session_id, trackName: name } }))
        end

        # The student's browser's SDP answer to the offer from #pull_tracks.
        # Cloudflare answers with an empty body, so there is nothing to return.
        def renegotiate(session_id, answer_sdp:)
          put("/sessions/#{session_id}/renegotiate", sessionDescription: { type: "answer", sdp: answer_sdp })
          nil
        end

        # Closes the tracks with these mids without waiting for the browser
        # (force), e.g. to cut off a student whose access has ended.
        def close_tracks(session_id, mids:)
          Result::Tracks.from(put("/sessions/#{session_id}/tracks/close",
            tracks: mids.map { |mid| { mid: mid } }, force: true))
        end
      end
    end
  end
end
