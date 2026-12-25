# frozen_string_literal: true

module Api
  # A cohort's teacher runs its live classes:
  #
  #   POST /api/live_sessions/:id/start     opens one planned in a chapter ("starting")
  #   POST /api/live_sessions/:id/publish   sends camera and microphone: it's live
  #   POST /api/live_sessions/:id/end       ends it
  #
  # Between the first two the teacher connects like everyone else
  # (LiveSessionParticipantsController). After a dropped connection they
  # connect and publish again.
  class LiveSessionsController < BaseController
    before_action :authenticate_user!
    before_action :set_taught_live_session

    def start
      return render_error(:plan_ended, :forbidden) if live_session.cohort.teacher.plan_ended?
      return render_error("live_session.already_started", :conflict) unless live_session.start

      render json: live_session_json(live_session)
    rescue ActiveRecord::RecordNotUnique # one starting or live class per cohort
      render_error("live_session.already_live", :conflict)
    end

    # The browser's SDP offer and its tracks: [{ mid:, track_name: }]. Answers
    # with Cloudflare's SDP.
    def publish
      return render_error("live_session.invalid_tracks", :unprocessable_content) unless valid_tracks?

      sdp = LiveSessions::Publish.call(live_session, offer_sdp: publish_params[:sdp], tracks:)
      return render_error("live_session.not_open", :conflict) if sdp.nil?

      render json: live_session_json(live_session).merge(sdp:)
    end

    def finish
      LiveSessions::Finish.call(live_session)
      render json: live_session_json(live_session)
    end

    private

    attr_accessor :live_session

    # A teacher whose plan has ended can still finish a class that's on.
    def set_taught_live_session
      self.live_session = LiveSession.find_by(id: live_session_params)
      return render_error(:not_found, :not_found) unless live_session&.member?(current_user)

      render_error(:teacher_only, :forbidden) unless live_session.taught_by?(current_user)
    end

    # The live session's id, from the URL (/api/live_sessions/:id/...).
    def live_session_params
      params.expect(:id)
    end

    def publish_params
      @publish_params ||= params.permit(:sdp, tracks: %i[mid track_name])
    end

    def tracks
      Array(publish_params[:tracks]).map { |track| { mid: track[:mid].to_s, track_name: track[:track_name].to_s } }
    end

    def track_names = tracks.pluck(:track_name)

    # At least one, each of a kind we know, none twice.
    def valid_tracks?
      publish_params[:sdp].present? && track_names.any? &&
        track_names.uniq == track_names && (track_names - Globals::LIVE_TRACK_NAMES).empty?
    end

    def live_session_json(live_session)
      live_session.as_json(only: %i[id cohort_id status started_at ended_at])
    end
  end
end
