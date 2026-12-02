# frozen_string_literal: true

require "rails_helper"

RSpec.describe PlanTranscodeJob, :video_storage, type: :job do
  include ActiveJob::TestHelper

  def plan(clip, content_type: "video/mp4")
    media_file = MediaFile.create!(status: "processing")
    key = "uploads/#{media_file.id}/#{SecureRandom.uuid}/#{VideoClips::FILES.fetch(clip)}"
    video_storage.upload_file(key, VideoClips.path(clip), content_type:)
    transcode = media_file.start_transcode!(key)
    described_class.perform_now(transcode)
    transcode.reload
  end

  it "probes, grabs a poster, writes slice rows plus an audio piece, and enqueues them" do
    transcode = nil

    expect { transcode = plan(:hd) }.to have_enqueued_job(EncodeChunkJob).at_least(:once)
    expected_slices = Video::SlicePlan.call(duration: transcode.duration, slice_seconds: Transcode.slice_seconds).size

    expect(transcode).to have_attributes(status: "encoding", has_audio: true, pieces_total: expected_slices + 1, pieces_done: 0)
    expect([ transcode.width, transcode.height ]).to eq(VideoClips::SIZES[:hd].values_at(:width, :height))
    expect(transcode.chunks.video.count).to eq(expected_slices)
    expect(transcode.chunks.audio.count).to eq(1)
    expect(enqueued_jobs.count { |j| j[:job] == EncodeAudioJob }).to eq(1)
    expect(transcode.media_file.poster).to be_attached
    expect(transcode.media_file.duration).to be_within(0.1).of(VideoClips::SECONDS)
  end

  it "has no audio piece for a silent video" do
    transcode = plan(:no_audio)

    expect(transcode.chunks.video).not_to be_empty
    expect(transcode.chunks.audio).to be_empty
    expect(transcode.pieces_total).to eq(transcode.chunks.video.count)
  end

  it "slices a longer video by slice_seconds" do
    allow(Transcode).to receive(:slice_seconds).and_return(Video::SEGMENT_SECONDS * 2)
    transcode = plan(:long)

    expect(transcode.chunks.video.pluck(:start_seconds))
      .to eq(Video::SlicePlan.call(duration: transcode.duration, slice_seconds: Video::SEGMENT_SECONDS * 2).map(&:first).map(&:to_f))
  end

  it "remuxes a streamed WebM first and slices the mezzanine" do
    transcode = plan(:webm_streamed, content_type: "video/webm")

    expect(transcode.source_key).to end_with(Video::Remuxer::MEZZANINE_NAME)
    expect(video_storage.exist?(transcode.source_key)).to be(true)
    expect(transcode.duration).to be_within(0.2).of(VideoClips::SECONDS)
    expect(transcode).to be_encoding
  end

  it "fails a non-video immediately, without retrying" do
    transcode = nil
    perform_enqueued_jobs(only: described_class) do
      media_file = MediaFile.create!(status: "processing")
      key = "uploads/#{media_file.id}/x/not_video.mp4"
      video_storage.upload_file(key, VideoClips.path(:not_video), content_type: "video/mp4")
      transcode = media_file.start_transcode!(key)
    end

    expect(transcode.reload).to be_failed
    expect(transcode.media_file.reload).to be_failed
    expect(transcode.chunks).to be_empty
  end

  it "does nothing unless the transcode is planning" do
    media_file = MediaFile.create!(status: "processing")
    transcode = media_file.start_transcode!("uploads/#{media_file.id}/missing.mp4")
    transcode.update!(status: "superseded")

    expect { described_class.perform_now(transcode) }.not_to raise_error
    expect(transcode.reload.chunks).to be_empty
  end
end
