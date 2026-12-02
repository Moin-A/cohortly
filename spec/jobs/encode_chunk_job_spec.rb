# frozen_string_literal: true

require "rails_helper"

RSpec.describe EncodeChunkJob, :video_storage, type: :job do
  include ActiveJob::TestHelper

  let(:slice) { Video::SEGMENT_SECONDS * 2 }

  before do
    allow(Video::EncoderSelector).to receive(:call).and_return("libx264")
    allow(Transcode).to receive(:slice_seconds).and_return(slice)
  end

  def planned(clip = :long)
    media_file = MediaFile.create!(status: "processing")
    key = "uploads/#{media_file.id}/#{SecureRandom.uuid}/#{VideoClips::FILES.fetch(clip)}"
    video_storage.upload_file(key, VideoClips.path(clip), content_type: "video/mp4")
    transcode = media_file.start_transcode!(key)
    PlanTranscodeJob.perform_now(transcode)
    transcode.reload
  end

  it "encodes its slice into both renditions with globally numbered segments" do
    transcode = planned
    chunk = transcode.chunks.video.second
    first_index = (chunk.start_seconds / Video::SEGMENT_SECONDS).to_i
    count = Video::SlicePlan.segment_count(chunk.duration_seconds)

    described_class.perform_now(chunk)

    Video::Renditions.for_probe(transcode.probe_result).each do |rendition|
      keys = video_storage.list("#{transcode.output_prefix}#{Video::Playlists.stream_dir(rendition)}/")
      expect(keys.map { File.basename(_1) }).to eq(Array.new(count) { Video.segment_name(first_index + _1) })
    end
    expect(chunk.reload).to have_attributes(status: "done", attempts: 1)
    expect(chunk.segment_durations.size).to eq(count)
    expect(transcode.reload.pieces_done).to eq(1)
  end

  it "goes to the priority queue for a short video" do
    chunk = planned.chunks.video.first

    expect(described_class.new(chunk).queue_name).to eq("transcode_priority")
  end

  it "exits without work when the transcode is no longer encoding (superseded)" do
    transcode = planned
    chunk = transcode.chunks.video.first
    transcode.update!(status: "superseded")
    allow(Video::Runner).to receive(:run!)

    described_class.perform_now(chunk)

    expect(Video::Runner).not_to have_received(:run!)
    expect(chunk.reload).to be_pending
  end

  it "exits without work when the chunk is already done (duplicate delivery)" do
    chunk = planned.chunks.video.first
    chunk.update!(status: "done")
    allow(Video::Runner).to receive(:run!)

    described_class.perform_now(chunk)

    expect(Video::Runner).not_to have_received(:run!)
  end

  it "retries ffmpeg failures, then fails the chunk, transcode and media file" do
    transcode = planned
    chunk = transcode.chunks.video.first
    allow(Video::Runner).to receive(:run!).and_raise(Video::TranscodeError, "encoder exploded")

    perform_enqueued_jobs(only: described_class) { described_class.perform_later(chunk) }

    expect(chunk.reload).to have_attributes(status: "failed", attempts: described_class::RETRY_ATTEMPTS)
    expect(transcode.reload).to be_failed
    expect(transcode.media_file.reload).to have_attributes(status: "failed")
    expect(transcode.failure_reason).to include("encoder exploded")
  end
end
