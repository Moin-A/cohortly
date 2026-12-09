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
      return render_error("live_session.not_open", :conflict) unless open_to_current_user?

      cloudflare_session = Cloudflare::Realtime::Api::Session.new.create
      participant = participant_class.find_or_initialize_by(live_session: @live_session, user: current_user)
      participant.update!(cloudflare_session_id: cloudflare_session.session_id, status: "connecting", left_at: nil)

      render json: participant_json(participant), status: :created
    rescue Cloudflare::Realtime::NotConfigured
      render_error("live_session.video_not_configured", :service_unavailable)
    rescue Cloudflare::Realtime::ApiError
      render_error("live_session.video_unavailable", :bad_gateway)
    end

    private

    def set_live_session
      @live_session = LiveSession.find_by(id: params[:live_session_id])
      render_error(:not_found, :not_found) unless @live_session&.cohort&.member?(current_user)
    end

    def teacher? = @live_session.cohort.taught_by?(current_user)

    def participant_class = teacher? ? LiveSessionParticipant::Teacher : LiveSessionParticipant::Student

    # The teacher can connect until the class ends; students only once it's live.
    def open_to_current_user? = teacher? ? !@live_session.ended? : @live_session.live?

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
