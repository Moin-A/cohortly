# frozen_string_literal: true

require "rails_helper"

# Instead of going live, the teacher uploads a video for a planned class. It
# takes the same way as a recording: in parts to storage, then the transcode.
RSpec.describe "Uploading a video instead of going live", :fake_video_storage, type: :request do
  include ActiveJob::TestHelper

  let(:teacher) { Teacher.create!(email: "t@example.com", password: "password123") }
  let(:cohort) { teacher.cohorts.create!(title: "React", status: "published", capacity: 10) }
  let(:live_session) { cohort.live_sessions.create!(status: "scheduled") }

  def headers = { "Authorization" => "Bearer #{AccessToken.encode(teacher)}" }

  def start(content_type: "video/mp4")
    post "/api/live_sessions/#{live_session.id}/recordings", headers:, params: { content_type: }, as: :json
  end

  def started
    start
    MediaFile.find(response.parsed_body.fetch("id"))
  end

  def uploaded
    started.tap do |recording|
      video_storage.upload_part(recording.upload_id, 1, "video")
      post "/api/recordings/#{recording.id}/complete", headers:, as: :json
      recording.reload
    end
  end

  def statuses
    query = "query($id: ID!) { cohort(id: $id) { liveSessions { status recordings { status } } } }"
    post "/graphql", headers:, params: { query:, variables: { id: cohort.id } }, as: :json
    response.parsed_body.dig("data", "cohort", "liveSessions").sole
  end

  it "counts the class as held once the video can be watched, and tells the cohort" do
    recording = uploaded
    expect(statuses).to eq("status" => "scheduled", "recordings" => [ { "status" => "processing" } ])

    expect { recording.transcode_ready!(recording.current_transcode) }
      .to have_broadcasted_to(cohort).from_channel(CohortChannel).with(type: "recording_ready", live_session_id: live_session.id)

    expect(statuses).to eq("status" => "ended", "recordings" => [ { "status" => "ready" } ])
    expect(live_session.reload.ended_at).to be_present
  end

  it "takes another video when the first one can't be processed" do
    recording = uploaded

    expect { recording.transcode_failed!(recording.current_transcode, "not a video") }
      .to have_broadcasted_to(cohort).from_channel(CohortChannel).with(type: "recording_failed", live_session_id: live_session.id)

    expect(live_session.reload).to be_scheduled
    start
    expect(response).to have_http_status(:created)
  end

  it "takes an iPhone's videos" do
    expect(started_with("video/quicktime")).to have_attributes(content_type: "video/quicktime", source_key: end_with(".mov"))
  end

  # Unlike a recording, the start of a video file is no use without the rest.
  it "throws away an upload that was given up, rather than saving the part that arrived" do
    given_up = started
    video_storage.upload_part(given_up.upload_id, 1, "vid")

    expect { start }.to have_enqueued_job(FinishRecordingJob).with(given_up)
    expect { perform_enqueued_jobs(only: FinishRecordingJob) }.not_to have_enqueued_job(PlanTranscodeJob)

    expect(MediaFile.exists?(given_up.id)).to be(false)
  end

  it "leaves an upload alone that finished after all" do
    recording = uploaded

    FinishRecordingJob.perform_now(recording)

    expect(recording.reload).to be_processing
  end

  it "needs a plan, like going live" do
    live_session
    teacher.current_subscription.cancel!

    start

    expect(response).to have_http_status(:forbidden)
    expect(MediaFile.count).to eq(0)
  end

  def started_with(content_type)
    start(content_type:)
    MediaFile.find(response.parsed_body.fetch("id"))
  end
end
