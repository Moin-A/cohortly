# frozen_string_literal: true

require "rails_helper"

RSpec.describe Transcode, type: :model do
  include ActiveJob::TestHelper

  let(:media_file) { MediaFile.create!(status: "processing") }
  let(:transcode) { media_file.start_transcode!("uploads/#{media_file.id}/x/original.mp4") }

  def add_chunks(count)
    chunks = Array.new(count) do |i|
      transcode.chunks.create!(index: i, kind: "video", start_seconds: i * Transcode.slice_seconds,
                               duration_seconds: Transcode.slice_seconds)
    end
    transcode.update!(status: "encoding", pieces_total: count)
    chunks
  end

  it "builds its output prefix and master key from the media file and its own id" do
    expect(transcode.output_prefix).to eq("media/#{media_file.id}/hls/#{transcode.id}/")
    expect(transcode.master_key).to eq("#{transcode.output_prefix}#{Video::Playlists::MASTER}")
  end

  it "routes short videos to the priority queue" do
    transcode.update!(duration: (Transcode::PRIORITY_MAX_DURATION - 1.second).to_f)
    expect(transcode.queue_name).to eq("transcode_priority")

    transcode.update!(duration: (Transcode::PRIORITY_MAX_DURATION + 1.second).to_f)
    expect(transcode.queue_name).to eq("transcode")
  end

  it "rebuilds a probe result from its columns" do
    transcode.update!(duration: 12.5, width: 1920, height: 1080, has_audio: false)

    expect(transcode.probe_result).to have_attributes(duration: 12.5, width: 1920, height: 1080, audio?: false)
    expect(transcode.probe_result).not_to be_remux_needed
  end

  it "completes pieces once each and enqueues assemble only for the last" do
    first, second = add_chunks(2)

    expect(transcode.complete_piece!(first, segment_durations: [ 6.0 ])).to be(false)
    expect(transcode.complete_piece!(first, segment_durations: [ 6.0 ])).to be(false) # duplicate delivery
    expect { expect(transcode.complete_piece!(second, segment_durations: [ 6.0 ])).to be(true) }
      .to have_enqueued_job(AssembleTranscodeJob).with(transcode)
    expect(transcode.reload).to have_attributes(pieces_done: 2, status: "assembling")
    expect(first.reload).to be_done
  end

  it "does not assemble a transcode that failed meanwhile" do
    only = add_chunks(1).first
    transcode.fail!("boom")

    expect { transcode.complete_piece!(only, segment_durations: [ 6.0 ]) }.not_to have_enqueued_job(AssembleTranscodeJob)
  end

  it "fails the media file too when it is the current transcode" do
    transcode.fail!("ffmpeg exploded")

    expect(transcode.reload).to be_failed
    expect(media_file.reload).to have_attributes(status: "failed", failure_reason: "ffmpeg exploded")
  end

  it "fails from a chunk" do
    chunk = add_chunks(1).first
    chunk.fail!("bad frames")

    expect(chunk.reload).to be_failed
    expect(transcode.reload.failure_reason).to include("bad frames")
  end

  it "finishes only from assembling and marks the media file ready" do
    transcode.update!(status: "assembling", duration: 10.0)

    expect(transcode.finish!).to be(true)
    expect(media_file.reload).to have_attributes(status: "ready", hls_key: transcode.master_key, duration: 10.0)
    expect(transcode.finish!).to be(false)
  end

  it "supersedes older transcodes when a new one starts" do
    old = transcode
    newer = media_file.start_transcode!("uploads/#{media_file.id}/y/original.mp4")

    expect(old.reload).to be_superseded
    expect(media_file.reload.current_transcode).to eq(newer)
    expect(old.finish!).to be(false)
  end

  it "counts a chunk start as an attempt" do
    chunk = add_chunks(1).first
    chunk.start!

    expect(chunk.reload).to have_attributes(status: "encoding", attempts: 1)
    expect(chunk.started_at).to be_present
  end
end
