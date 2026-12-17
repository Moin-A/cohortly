# frozen_string_literal: true

require "rails_helper"

# The teacher's browser records a live class and PUTs the video to storage in
# parts. Rails opens the upload, signs each part, and joins them.
RSpec.describe "Recording a live class", :fake_video_storage, type: :request do
  include ActiveJob::TestHelper

  let(:teacher) { Teacher.create!(email: "t@example.com", password: "password123") }
  let(:student) { Student.create!(email: "s@example.com", password: "password123") }
  let(:cohort) { teacher.cohorts.create!(title: "React", status: "published", capacity: 10).tap { |c| c.enroll(student) } }
  let(:live_session) { cohort.live_sessions.create!(status: "live", started_at: 5.minutes.ago) }

  def as(user) = { "Authorization" => "Bearer #{AccessToken.encode(user)}" }

  def start(user = teacher, content_type: "video/webm;codecs=vp8,opus")
    post "/api/live_sessions/#{live_session.id}/recordings", headers: as(user), params: { content_type: }, as: :json
  end

  def started
    start
    MediaFile.find(response.parsed_body.fetch("id"))
  end

  def part(recording, number = 1, user: teacher)
    post "/api/recordings/#{recording.id}/parts", headers: as(user), params: { part_number: number }, as: :json
  end

  def complete(recording, user: teacher) = post("/api/recordings/#{recording.id}/complete", headers: as(user), as: :json)

  it "records in parts, then joins them and starts the transcode, even after the class has ended" do
    recording = started
    expect(response).to have_http_status(:created)
    expect(recording).to have_attributes(live_session:, user: teacher, status: "recording", content_type: "video/webm")

    part(recording, 2)
    expect(response.parsed_body["url"]).to include("uploadId=#{recording.upload_id}", "partNumber=2")

    video_storage.upload_part(recording.upload_id, 2, "world")
    video_storage.upload_part(recording.upload_id, 1, "hello ")
    live_session.update!(status: "ended")
    expect { complete(recording) }.to have_enqueued_job(PlanTranscodeJob).once

    expect(response).to have_http_status(:no_content)
    expect(recording.reload).to have_attributes(status: "processing", upload_id: nil)
    expect(video_storage.read(recording.source_key)).to eq("hello world")
  end

  it "can be completed twice, but takes no more parts" do
    recording = started
    video_storage.upload_part(recording.upload_id, 1, "video")
    complete(recording)

    expect { complete(recording) }.not_to have_enqueued_job(PlanTranscodeJob)
    expect(response).to have_http_status(:no_content)

    part(recording, 2)
    expect(response).to have_http_status(:conflict)
  end

  it "can be completed later when storage is down" do
    recording = started
    video_storage.upload_part(recording.upload_id, 1, "video")
    allow(video_storage).to receive(:complete_multipart_upload).and_raise(Video::StorageUnavailable)

    complete(recording)

    expect(response).to have_http_status(:service_unavailable)
    expect(recording.reload).to have_attributes(status: "recording", upload_id: be_present)
  end

  it "deletes a recording that never got any video" do
    recording = started

    complete(recording)

    expect(response).to have_http_status(:no_content)
    expect(MediaFile.exists?(recording.id)).to be(false)
  end

  it "saves the earlier recording when the teacher's page starts a new one" do
    earlier = started
    video_storage.upload_part(earlier.upload_id, 1, "video")

    expect { start }.to have_enqueued_job(FinishRecordingJob).with(earlier)
    perform_enqueued_jobs(only: FinishRecordingJob)

    expect(live_session.recordings.map(&:status)).to eq(%w[processing recording])
  end

  it "is only for a class that's live" do
    live_session.update!(status: "ended")

    start

    expect(response).to have_http_status(:conflict)
    expect(MediaFile.count).to eq(0)
  end

  it "refuses types browsers don't record and part numbers storage doesn't take" do
    start(content_type: "image/png")
    expect(response).to have_http_status(:unprocessable_content)

    recording = started
    [ 0, Globals::RECORDING_MAX_PARTS + 1 ].each do |number|
      part(recording, number)
      expect(response).to have_http_status(:unprocessable_content)
    end
  end

  it "is only for the class's teacher" do
    start(student)
    expect(response).to have_http_status(:forbidden)

    other = Teacher.create!(email: "o@example.com", password: "password123")
    start(other)
    expect(response).to have_http_status(:not_found)

    recording = started
    [ student, other ].each do |user|
      part(recording, user:)
      expect(response).to have_http_status(:not_found)
      complete(recording, user:)
      expect(response).to have_http_status(:not_found)
    end
    expect(recording.reload).to be_recording
  end
end
