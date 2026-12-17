# frozen_string_literal: true

module LiveSessions
  # Puts the teacher on air: sends their browser's offer and tracks to
  # Cloudflare, and the class is live. Publishing again, after a reconnect
  # (LiveSessions::Connect), tells the students to pull the new tracks.
  #
  # Cloudflare is called before anything is saved, so if it fails
  # (Cloudflare::Realtime::ApiError) the class stays as it was. The caller
  # checks that the user teaches the class.
  #
  #   LiveSessions::Publish.call(live_session, offer_sdp:, tracks: [{ mid: "0", track_name: "audio" }])
  #   # => Cloudflare's SDP answer for the browser, or nil when the class isn't
  #   #    open or the teacher hasn't connected
  class Publish
    def self.call(live_session, offer_sdp:, tracks:, realtime: Cloudflare::Realtime::Api::Session.new)
      new(live_session, offer_sdp:, tracks:, realtime:).call
    end

    def initialize(live_session, offer_sdp:, tracks:, realtime:)
      @live_session = live_session
      @offer_sdp = offer_sdp
      @tracks = tracks
      @realtime = realtime
    end

    def call
      return unless live_session.on? && teacher&.cloudflare_session_id

      answer = realtime.push_tracks(teacher.cloudflare_session_id, offer_sdp:, tracks:)
      event = go_live
      return if event.nil?

      CohortChannel.broadcast_to(live_session.cohort, { type: event, live_session_id: live_session.id })
      answer.sdp
    end

    private

    attr_reader :live_session, :offer_sdp, :tracks, :realtime

    def teacher = live_session.teacher

    # The event to tell the cohort; nil if the class ended while Cloudflare
    # was answering. The lock keeps it from ending halfway through.
    def go_live
      live_session.with_lock do
        next unless live_session.on?

        event = live_session.live? ? "tracks_changed" : "stream_started"
        teacher.update!(status: "connected", track_names: tracks.pluck(:track_name), joined_at: teacher.joined_at || Time.current)
        live_session.update!(status: "live", started_at: live_session.started_at || Time.current)
        event
      end
    end
  end
end
