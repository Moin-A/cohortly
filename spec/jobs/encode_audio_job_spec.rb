# frozen_string_literal: true

require "rails_helper"
require "open3"

RSpec.describe EncodeAudioJob, :video_storage, type: :job do
  it "encodes the whole audio track once, stereo, and completes its piece" do
    media_file = MediaFile.create!(status: "processing")
    key = "uploads/#{media_file.id}/#{SecureRandom.uuid}/hd.mp4"
    video_storage.upload_file(key, VideoClips.path(:hd), content_type: "video/mp4")
    transcode = media_file.start_transcode!(key)
    PlanTranscodeJob.perform_now(transcode)
    chunk = transcode.reload.chunks.audio.first

    described_class.perform_now(chunk)

    keys = video_storage.list("#{transcode.output_prefix}#{Video::Playlists::AUDIO_DIR}/")
    expect(keys).not_to be_empty
    expect(chunk.reload).to be_done
    expect(chunk.segment_durations.sum).to be_within(0.2).of(VideoClips::SECONDS)

    Dir.mktmpdir do |dir|
      segment = File.join(dir, "seg.ts")
      video_storage.download(keys.first, segment)
      channels, _ = Open3.capture2("ffprobe", "-v", "error", "-show_entries", "stream=channels", "-of", "csv=p=0", segment)
      expect(channels.to_i).to eq(2)
    end
  end
end
