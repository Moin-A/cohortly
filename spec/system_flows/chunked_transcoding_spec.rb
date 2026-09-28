# frozen_string_literal: true

require "rails_helper"
require "open3"

# Upload → start → plan → slices + audio → assemble, all inline, against
# RustFS. Then the published HLS is downloaded and checked as one stream.
RSpec.describe "Chunked transcoding end to end", :video_storage do
  include ActiveJob::TestHelper

  # Two segments per slice: the 30-second clip becomes 3 slices (12, 12, 6).
  let(:slice_seconds) { Video::SEGMENT_SECONDS * 2 }

  before do
    allow(Transcode).to receive(:slice_seconds).and_return(slice_seconds)
    allow(Video::EncoderSelector).to receive(:call).and_return("libx264")
  end

  def upload(clip, content_type:)
    media_file = nil
    perform_enqueued_jobs do
      media_file = MediaFile.create!(file: { io: File.open(VideoClips.path(clip)), filename: VideoClips::FILES.fetch(clip), content_type: })
    end
    media_file.reload
  end

  def frame_count(source)
    out, _ = Open3.capture2("ffprobe", "-v", "error", "-count_frames", "-select_streams", "v:0",
                            "-show_entries", "stream=nb_read_frames", "-of", "csv=p=0", source.to_s)
    out.to_i
  end

  def download_hls(transcode, dir)
    video_storage.list(transcode.output_prefix).each do |key|
      video_storage.download(key, File.join(dir, key.delete_prefix(transcode.output_prefix)))
    end
    File.join(dir, Video::Playlists::MASTER)
  end

  it "joins the slices into a stream with exactly the source's frames, in sync with audio" do
    media_file = upload(:long, content_type: "video/mp4")
    transcode = media_file.current_transcode

    expect(media_file).to be_ready
    expect(transcode.chunks.video.count).to eq(Video::SlicePlan.call(duration: transcode.duration, slice_seconds:).size)
    expect(transcode.chunks.video.count).to be > 1
    expect(video_storage.tags(transcode.source_key)).to eq(Video::Storage::TRANSCODED_TAG)

    Dir.mktmpdir do |dir|
      master = download_hls(transcode, dir)
      source_frames = frame_count(VideoClips.path(:long))

      expect(source_frames).to be_positive
      expect(frame_count(master)).to eq(source_frames)
      expect(transcode.audio_segment_durations.sum).to be_within(Video::Verifier::DURATION_TOLERANCE).of(transcode.duration)
    end
  end

  it "handles a browser-recorded WebM through the remux fallback" do
    media_file = upload(:webm_streamed, content_type: "video/webm")

    expect(media_file).to be_ready
    expect(media_file.current_transcode.source_key).to end_with(Video::Remuxer::MEZZANINE_NAME)
  end
end
