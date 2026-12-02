# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::Verifier, :fake_video_storage do
  let(:seg) { Video::SEGMENT_SECONDS.to_f }
  let(:media_file) { MediaFile.create!(status: "processing") }
  let(:transcode) do
    t = media_file.start_transcode!("uploads/#{media_file.id}/x.mp4")
    t.update!(status: "assembling", duration: seg * 2, width: 1280, height: 720, has_audio: true, pieces_total: 2, pieces_done: 2)
    t.chunks.create!(index: 0, kind: "video", start_seconds: 0, duration_seconds: seg * 2, status: "done", segment_durations: [ seg, seg ])
    t.chunks.create!(index: 1, kind: "audio", start_seconds: 0, duration_seconds: seg * 2, status: "done", segment_durations: [ seg, seg ])
    t
  end

  def publish(video_segments: 2, audio_segments: 2, master: true)
    prefix = transcode.output_prefix
    video_segments.times { |i| video_storage.put_hls("#{prefix}stream_720p/#{Video.segment_name(i)}", "ts") }
    audio_segments.times { |i| video_storage.put_hls("#{prefix}audio/#{Video.segment_name(i)}", "ts") }
    video_storage.put_hls("#{prefix}stream_720p/index.m3u8", "#EXTM3U\n")
    video_storage.put_hls("#{prefix}audio/index.m3u8", "#EXTM3U\n")
    video_storage.put_hls(transcode.master_key, "#EXTM3U\n") if master
  end

  it "passes complete output" do
    publish

    expect { described_class.call(transcode, storage: video_storage) }.not_to raise_error
  end

  it "fails on a missing segment" do
    publish(video_segments: 1)

    expect { described_class.call(transcode, storage: video_storage) }.to raise_error(Video::VerificationError, /720p/)
  end

  it "fails when video duration drifts from the source" do
    publish
    transcode.update!(duration: seg * 2 + described_class::DURATION_TOLERANCE * 2)

    expect { described_class.call(transcode, storage: video_storage) }.to raise_error(Video::VerificationError, /duration/)
  end

  it "fails when the master playlist is missing" do
    publish(master: false)

    expect { described_class.call(transcode, storage: video_storage) }.to raise_error(Video::VerificationError, /master/)
  end
end
