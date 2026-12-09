# frozen_string_literal: true

module Api
  #   POST /api/live_sessions/:live_session_id/participant   connect to a live class
  #
  # Gives the signed-in user a new Cloudflare session (sessions/new) for this
  # class and saves it on their participant row. Teacher and students make
  # the same call: Cloudflare's session is the same for both, and the row's
  # type (LiveSessionParticipant::Teacher or ::Student) says which they are.
  # Calling it again (a reconnect) reuses the row with a new Cloudflare session.
  #
  # The Cloudflare session id stays in Rails: the browser never sends or sees it.
  class LiveSessionParticipantsController < BaseController
    before_action :authenticate_user!
    before_action :set_live_session

    def create
      return render_error("live_session.not_open", :conflict) unless live_session.open_to?(current_user)

      participant = LiveSessions::Connect.call(live_session, current_user)

      render json: participant_json(participant), status: :created
    end

    private

    attr_accessor :live_session

    def set_live_session
      self.live_session = LiveSession.find_by(id: live_session_params)
      render_error(:not_found, :not_found) unless live_session&.member?(current_user)
    end

    # The live session's id, from the URL (/api/live_sessions/:live_session_id/participant).
    def live_session_params
      params.require(:live_session_id)
    end

    def participant_json(participant)
      {
        id: participant.id,
        live_session_id: participant.live_session_id,
        role: participant.type.demodulize.underscore, # "teacher" or "student"
        status: participant.status
      }
    end
  end
end
