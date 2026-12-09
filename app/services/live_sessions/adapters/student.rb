# frozen_string_literal: true

module LiveSessions
  module Adapters
    # A student watching: two steps, because Cloudflare makes the offer.
    #
    #   watch    pulls the teacher's tracks into a new session for the
    #            student; returns Cloudflare's SDP offer for their browser
    #   answer   passes the browser's SDP answer back (renegotiate); the
    #            student is connected once Cloudflare accepts it
    class Student < Base
      def watch
        raise NotAllowed, "Only members of this cohort can watch" unless live_session.cohort.member?(user)

        teacher = live_session.teacher
        raise NotLive, "This session isn't live" unless live_session.live? && teacher&.connected?

        open_cloudflare_session!
        result = api.pull_tracks(participant.cloudflare_session_id,
                                 from_session_id: teacher.cloudflare_session_id, track_names: teacher.track_names)
        Connection.new(participant: participant, sdp: result.sdp)
      rescue Cloudflare::Realtime::ApiError
        left!
        raise
      end

      def answer(answer_sdp:)
        raise NotLive, "Start watching first" unless participant.persisted? && participant.connecting?

        api.renegotiate(participant.cloudflare_session_id, answer_sdp: answer_sdp)
        connected!
        Connection.new(participant: participant, sdp: nil)
      rescue Cloudflare::Realtime::ApiError
        left!
        raise
      end

      private

      def participant_class = LiveSessionParticipant::Student
    end
  end
end
