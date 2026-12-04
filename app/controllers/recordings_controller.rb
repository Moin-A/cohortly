# frozen_string_literal: true

# Browser recordings, Loom-style. The page records with MediaRecorder and PUTs
# the video to S3 in parts while recording; the video never passes through
# Rails. These actions only manage the S3 multipart upload:
#
#   POST   /recordings               open it         → { id }
#   POST   /recordings/:id/parts     sign one part   → { url }
#   POST   /recordings/:id/complete  join the parts, start the transcode
#   DELETE /recordings/:id           cancel it
class RecordingsController < ApplicationController
  before_action :authenticate_user!
  before_action :set_recording, only: %i[parts complete destroy]

  def new; end

  def show
    @media_file = current_user.media_files.find(params[:id])
  end

  def create
    recording = MediaFile.start_recording!(user: current_user, content_type: params.require(:content_type))
    render json: { id: recording.id }, status: :created
  rescue ArgumentError => e
    render json: { error: e.message }, status: :unprocessable_content
  end

  def parts
    render json: { url: @recording.recording_part_url(params.require(:part_number).to_i) }
  rescue ArgumentError => e
    render json: { error: e.message }, status: :unprocessable_content
  end

  def complete
    @recording.finish_recording!
    render json: { url: recording_path(@recording) }
  rescue Video::Storage::NoParts
    render json: { error: "Nothing was recorded." }, status: :unprocessable_content
  end

  def destroy
    @recording.discard_recording!
    head :no_content
  end

  private

  # Only the owner's recordings that are still receiving parts.
  def set_recording
    @recording = current_user.media_files.recording.find(params[:id])
  end
end
