# frozen_string_literal: true

require "rails_helper"

RSpec.describe SweepAbandonedRecordingsJob, :fake_video_storage do
  include ActiveJob::TestHelper

  def recording(idle_for:, status: "recording")
    MediaFile.start_recording!(user: nil, content_type: "video/webm").tap do |media_file|
      video_storage.upload_part(media_file.upload_id, 1, "video")
      media_file.update_columns(status:, updated_at: idle_for.ago)
    end
  end

  def sweep = perform_enqueued_jobs(only: FinishRecordingJob) { described_class.perform_now }

  let(:too_long) { Globals::RECORDING_ABANDONED_AFTER + 1.minute }

  it "saves recordings that stopped sending parts, or were interrupted while being joined" do
    abandoned = [ recording(idle_for: too_long), recording(idle_for: too_long, status: "uploading") ]

    expect { sweep }.to have_enqueued_job(PlanTranscodeJob).twice

    expect(abandoned.map { |r| r.reload.status }).to all(eq("processing"))
  end

  it "leaves recordings that are still going, and finished videos" do
    going = recording(idle_for: Globals::RECORDING_ABANDONED_AFTER - 1.minute)
    finished = recording(idle_for: 1.year, status: "ready")

    sweep

    expect(going.reload).to be_recording
    expect(finished.reload).to be_ready
  end
end
