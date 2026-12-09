# frozen_string_literal: true

module LiveSessions
  module Adapters
    # The teacher going live: creates the cohort's live session, pushes the
    # teacher's tracks to Cloudflare, and only then marks the session live.
    class Teacher < Base
      # The browser's SDP offer and its tracks ([{ mid:, track_name: }]) in;
      # a Connection with Cloudflare's SDP answer out.
      def self.go_live(cohort:, user:, offer_sdp:, tracks:, api: Cloudflare::Realtime::Api::Session.new)
        raise NotAllowed, "Only the cohort's teacher can go live" unless cohort.teacher_id == user.id

        new(live_session: start_session(cohort), user: user, api: api).publish(offer_sdp: offer_sdp, tracks: tracks)
      end

      # The partial unique index allows one starting or live session per
      # cohort, so a double click or a second tab can't start two.
      def self.start_session(cohort)
        cohort.live_sessions.create!
      rescue ActiveRecord::RecordNotUnique
        raise AlreadyLive, "This cohort is already live"
      end
      private_class_method :start_session

      def publish(offer_sdp:, tracks:)
        open_cloudflare_session!
        result = api.push_tracks(participant.cloudflare_session_id, offer_sdp: offer_sdp, tracks: tracks)

        connected!(track_names: result.tracks.map(&:track_name))
        live_session.update!(status: "live", started_at: Time.current)
        Connection.new(participant: participant, sdp: result.sdp)
      rescue Cloudflare::Realtime::ApiError
        # Nobody was told the session started, so it just ends.
        left!
        live_session.update!(status: "ended", ended_at: Time.current)
        raise
      end

      private

      def participant_class = LiveSessionParticipant::Teacher
    end
  end
end
