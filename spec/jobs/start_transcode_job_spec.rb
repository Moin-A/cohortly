# frozen_string_literal: true

require "rails_helper"

RSpec.describe StartTranscodeJob, :fake_video_storage, type: :job do
  include ActiveJob::TestHelper

  def create_video
    MediaFile.create!(file: { io: File.open(VideoClips.path(:short)), filename: "clip.mp4", content_type: "video/mp4" })
  end

  it "copies the upload to video storage and starts a transcode" do
    media_file = create_video

    expect { described_class.perform_now(media_file, media_file.file.blob.id) }.to have_enqueued_job(PlanTranscodeJob)
    media_file.reload
    expect(media_file.source_key).to start_with("uploads/#{media_file.id}/")
    expect(video_storage.read(media_file.source_key).bytesize).to eq(media_file.file.blob.byte_size)
    expect(media_file.current_transcode).to be_planning
  end

  it "does nothing if the file was replaced before it ran" do
    media_file = create_video
    stale_blob_id = media_file.file.blob.id
    media_file.update!(file: { io: File.open(VideoClips.path(:short)), filename: "new.mp4", content_type: "video/mp4" })

    expect { described_class.perform_now(media_file, stale_blob_id) }.not_to have_enqueued_job(PlanTranscodeJob)
  end
end
