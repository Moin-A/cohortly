# frozen_string_literal: true

module LiveSessions
  # Gives a student the teacher's video, in two steps, because Cloudflare
  # makes the offer here and the browser answers:
  #
  #   watch = LiveSessions::Watch.new(live_session, user)
  #   watch.offer                  # => Cloudflare's SDP offer for the browser
  #   watch.accept(answer_sdp)     # => true once the video can flow
  #
  # Watching again, after a dropped connection or when the teacher has
  # reconnected, starts over with a new offer. Both return nil when there's
  # nothing to watch. The caller checks that the user may watch
  # (LiveSession#member?).
  class Watch
    def initialize(live_session, user, realtime: Cloudflare::Realtime::Api::Session.new)
      @live_session = live_session
      @user = user
      @realtime = realtime
    end

    def offer
      return unless live_session.live? && on_air?

      viewer = Connect.call(live_session, user, realtime:)
      realtime.pull_tracks(viewer.cloudflare_session_id,
                           from_session_id: teacher.cloudflare_session_id, track_names: teacher.track_names).sdp
    end

    def accept(answer_sdp)
      viewer = live_session.students.find_by(user:)
      return unless live_session.live? && viewer&.cloudflare_session_id

      realtime.renegotiate(viewer.cloudflare_session_id, answer_sdp:)
      viewer.update!(status: "connected", joined_at: viewer.joined_at || Time.current)
    end

    private

    attr_reader :live_session, :user, :realtime

    def teacher = live_session.teacher

    # False in the moment between the teacher reconnecting and publishing:
    # their new Cloudflare session has no video yet.
    def on_air? = teacher&.connected? && teacher.track_names.any?
  end
end
