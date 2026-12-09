# frozen_string_literal: true

module LiveSessions
  # Connects a user to a live class: a new Cloudflare session (sessions/new),
  # saved on their participant row (a Teacher or a Student, see
  # LiveSession#participant_class_for). Calling it again, on a reconnect,
  # reuses the row with the new Cloudflare session.
  #
  # Cloudflare is called before anything is saved, so if it fails
  # (Cloudflare::Realtime::ApiError) no row is written. The caller checks
  # that the user may connect (LiveSession#member?, #open_to?).
  #
  #   LiveSessions::Connect.call(live_session, user) # => the participant
  class Connect
    def self.call(live_session, user, realtime: Cloudflare::Realtime::Api::Session.new)
      new(live_session, user, realtime:).call
    end

    def initialize(live_session, user, realtime:)
      @live_session = live_session
      @user = user
      @realtime = realtime
    end

    def call
      cloudflare_session = realtime.create
      participant.update!(cloudflare_session_id: cloudflare_session.session_id, status: "connecting", left_at: nil)
      participant
    end

    private

    attr_reader :live_session, :user, :realtime

    def participant
      @participant ||= participant_class.find_or_initialize_by(live_session:, user:)
    end

    # LiveSessionParticipant::Teacher or ::Student.
    def participant_class = live_session.participant_class_for(user)
  end
end
