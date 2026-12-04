# frozen_string_literal: true

require "rails_helper"

# The browser records with MediaRecorder and sends the video straight to S3 in
# parts. Rails only opens the upload, signs a URL per part, and finishes it.
RSpec.describe "Recordings", :fake_video_storage, type: :request do
  include Devise::Test::IntegrationHelpers

  let(:user) { User.create!(email: "rec@example.com", password: "password123", confirmed_at: Time.current) }
  before { sign_in user }

  def json = response.parsed_body

  def start_recording(content_type: "video/webm;codecs=vp9,opus")
    post recordings_path, params: { content_type: }, as: :json
    MediaFile.find(json.fetch("id"))
  end

  describe "POST /recordings" do
    it "opens an upload and returns only the record's id" do
      recording = start_recording

      expect(response).to have_http_status(:created)
      expect(json.keys).to eq(%w[id])
      expect(recording).to have_attributes(user:, status: "recording", content_type: "video/webm")
      expect(recording.source_key).to end_with(".webm")
      expect(video_storage.open_upload?(recording.upload_id)).to be(true)
    end

    it "uses .mp4 for Safari's recordings" do
      expect(start_recording(content_type: "video/mp4").source_key).to end_with(".mp4")
    end

    it "rejects types a browser recorder doesn't produce" do
      post recordings_path, params: { content_type: "image/png" }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(MediaFile.count).to eq(0)
    end
  end

  describe "POST /recordings/:id/parts" do
    it "signs a URL for the requested part" do
      recording = start_recording
      post parts_recording_path(recording), params: { part_number: 3 }, as: :json

      expect(response).to have_http_status(:ok)
      expect(json.fetch("url")).to include("uploadId=#{recording.upload_id}", "partNumber=3")
    end

    it "rejects part numbers S3 doesn't allow" do
      recording = start_recording
      post parts_recording_path(recording), params: { part_number: MediaFile::MAX_RECORDING_PARTS + 1 }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
    end

    it "doesn't sign for someone else's recording" do
      recording = start_recording
      sign_in User.create!(email: "other@example.com", password: "password123", confirmed_at: Time.current)
      post parts_recording_path(recording), params: { part_number: 1 }, as: :json

      expect(response).to have_http_status(:not_found)
    end
  end

  describe "POST /recordings/:id/complete" do
    it "joins the parts and starts the transcode" do
      recording = start_recording
      video_storage.upload_part(recording.upload_id, 2, "world")
      video_storage.upload_part(recording.upload_id, 1, "hello ")

      expect { post complete_recording_path(recording), as: :json }.to have_enqueued_job(PlanTranscodeJob)

      expect(response).to have_http_status(:ok)
      expect(json.fetch("url")).to eq(recording_path(recording))
      expect(video_storage.read(recording.source_key)).to eq("hello world")
      expect(recording.reload).to have_attributes(status: "processing", upload_id: nil)
    end

    it "discards a recording that never got a part" do
      recording = start_recording
      post complete_recording_path(recording), as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(MediaFile.exists?(recording.id)).to be(false)
    end
  end

  describe "DELETE /recordings/:id" do
    it "aborts the upload and removes the record" do
      recording = start_recording
      delete recording_path(recording), as: :json

      expect(response).to have_http_status(:no_content)
      expect(video_storage.open_upload?(recording.upload_id)).to be(false)
      expect(MediaFile.exists?(recording.id)).to be(false)
    end
  end

  it "requires signing in" do
    sign_out user
    post recordings_path, params: { content_type: "video/webm" }, as: :json

    expect(response).to have_http_status(:unauthorized)
  end
end
