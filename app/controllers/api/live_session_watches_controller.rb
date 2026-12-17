# frozen_string_literal: true

module Api
  # An enrolled student watches a live class (LiveSessions::Watch):
  #
  #   POST /api/live_sessions/:live_session_id/watch   → Cloudflare's SDP offer
  #   PUT  /api/live_sessions/:live_session_id/watch   the browser's SDP answer
  class LiveSessionWatchesController < BaseController
    before_action :authenticate_user!
    before_action :set_live_session

    def create
      sdp = watch.offer
      return render_error("live_session.not_open", :conflict) if sdp.nil?

      render json: { sdp: }, status: :created
    end

    def update
      return render_error("live_session.not_open", :conflict) unless watch.accept(params.expect(:sdp))

      head :no_content
    end

    private

    attr_accessor :live_session

    # Not for its teacher: watching would take over the row they publish with.
    def set_live_session
      self.live_session = LiveSession.find_by(id: params.expect(:live_session_id))
      return render_error(:not_found, :not_found) unless live_session&.member?(current_user)

      render_error("live_session.students_only", :forbidden) if live_session.taught_by?(current_user)
    end

    def watch = @watch ||= LiveSessions::Watch.new(live_session, current_user)
  end
end
