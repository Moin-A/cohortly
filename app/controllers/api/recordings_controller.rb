# frozen_string_literal: true

module Api
  # The teacher's browser records a live class and sends it straight to
  # storage, in parts, during the class (BrowserRecording):
  #
  #   POST /api/live_sessions/:live_session_id/recordings   opens one → { id }
  #   POST /api/recordings/:id/parts                        → { url } to PUT a part to
  #   POST /api/recordings/:id/complete                     joins the parts
  #
  # A class that hasn't started takes a video file the same way, instead of
  # going live.
  #
  # Then the cohort's members can watch it, as HLS:
  #
  #   GET /api/recordings/:id/hls/master.m3u8               the qualities there are
  #   GET /api/recordings/:id/hls/stream_720p/index.m3u8    one's pieces, as signed links to storage
  class RecordingsController < BaseController
    before_action :authenticate_user!
    before_action :set_live_session, only: :create
    before_action :set_recording, only: %i[parts complete]

    def create
      return render_error(:plan_ended, :forbidden) if live_session.scheduled? && live_session.cohort.teacher.plan_ended?

      recording = LiveSessions::Record.call(live_session, content_type: params.expect(:content_type))
      return render_error("live_session.not_open", :conflict) if recording.nil?

      render json: { id: recording.id }, status: :created
    end

    def parts
      part_number = params.expect(:part_number).to_i
      unless part_number.between?(1, Globals::RECORDING_MAX_PARTS)
        return render_error("recording.invalid_part", :unprocessable_content)
      end

      render json: { url: recording.recording_part_url(part_number) }
    end

    def complete
      recording.finish_recording!
      head :no_content
    end

    def hls
      recording = MediaFile.find_by(id: params.expect(:id))
      unless recording&.hls_key && recording.live_session&.member?(current_user)
        return render_error(:not_found, :not_found)
      end

      render plain: Video::Playlists.for_browser(File.join(File.dirname(recording.hls_key), params.expect(:playlist))),
             content_type: Video::Storage::CONTENT_TYPES.fetch(".m3u8")
    end

    private

    attr_accessor :live_session, :recording

    def set_live_session
      self.live_session = LiveSession.find_by(id: params.expect(:live_session_id))
      return render_error(:not_found, :not_found) unless live_session&.member?(current_user)

      render_error(:teacher_only, :forbidden) unless live_session.taught_by?(current_user)
    end

    # Only your own.
    def set_recording
      self.recording = MediaFile.where.not(live_session_id: nil).find_by(id: params.expect(:id), user: current_user)
      render_error(:not_found, :not_found) if recording.nil?
    end
  end
end
