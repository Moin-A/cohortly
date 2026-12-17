# frozen_string_literal: true

module LiveSessions
  # Ends a class for everyone. Ending it again changes nothing. The caller
  # checks that the user teaches the class.
  #
  #   LiveSessions::Finish.call(live_session)
  class Finish
    def self.call(live_session, realtime: Cloudflare::Realtime::Api::Session.new)
      new(live_session, realtime:).call
    end

    def initialize(live_session, realtime:)
      @live_session = live_session
      @realtime = realtime
    end

    def call
      return unless mark_ended

      broadcast_stream_ended
      stop_video
    end

    private

    attr_reader :live_session, :realtime

    # False if it isn't on (any more).
    def mark_ended
      live_session.with_lock do
        next false unless live_session.on?

        end_live_session
        end_participants
        true
      end
    end

    def end_live_session = live_session.update!(status: "ended", ended_at: Time.current)

    # The teacher too. Those who had already left keep their own time.
    def end_participants
      live_session.participants.where.not(status: "left").update_all(status: "left", left_at: ended_at, updated_at: ended_at)
    end

    def ended_at = live_session.ended_at

    # Tells everyone with the cohort open that the class is over.
    def broadcast_stream_ended
      CohortChannel.broadcast_to(live_session.cohort, { type: "stream_ended", live_session_id: live_session.id })
    end

    # Cuts the video off at Cloudflare, without relying on the teacher's
    # browser. The class has ended either way: Cloudflare drops a session
    # nobody is connected to by itself.
    def stop_video
      session_id = live_session.teacher&.cloudflare_session_id
      return if session_id.nil?

      mids = realtime.show(session_id).tracks.map(&:mid)
      realtime.close_tracks(session_id, mids:) if mids.any?
    rescue Cloudflare::Realtime::ApiError => e
      Rails.logger.warn("Live session #{live_session.id} ended, but its video wasn't closed: #{e.message}")
    end
  end
end
