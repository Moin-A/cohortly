# frozen_string_literal: true

require "rails_helper"
require "open3"

RSpec.describe EncodeAudioJob, :video_storage, type: :job do
  include ActiveJob::TestHelper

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

  def encode(clip = :hd)
    media_file = MediaFile.create!(status: "processing")
    key = "uploads/#{media_file.id}/#{SecureRandom.uuid}/#{VideoClips::FILES.fetch(clip)}"
    video_storage.upload_file(key, VideoClips.path(clip), content_type: "video/mp4")
    transcode = media_file.start_transcode!(key)
    PlanTranscodeJob.perform_now(transcode)
    [ transcode.reload, transcode.chunks.audio.first ]
  end

  def subs_key(transcode, name) = "#{transcode.output_prefix}#{Video::Captions::DIR}/#{name}"

  it "does no transcription unless it is switched on" do
    transcode, chunk = encode
    expect(Video::Transcriber).not_to receive(:default)

    described_class.perform_now(chunk)

    expect(chunk.reload).to be_done
    expect(video_storage.exist?(subs_key(transcode, Video::Playlists::INDEX))).to be(false)
  end

  context "with transcription" do
    include_context "with transcription"

    it "writes captions and a subtitles playlist next to the audio" do
      pcm_sizes = []
      allow(transcriber).to receive(:transcribe_file) do |path|
        pcm_sizes << File.size(path)
        words([ "Hello", 1.0, 1.4 ], [ "there.", 1.5, 2.0 ])
      end
      transcode, chunk = encode

      described_class.perform_now(chunk)

      expect(video_storage.read(subs_key(transcode, Video::Captions::FILE))).to include("00:00:01.000 --> 00:00:02.000\nHello there.")
      expect(video_storage.read(subs_key(transcode, Video::Playlists::INDEX))).to include(Video::Captions::FILE, "#EXT-X-ENDLIST")
      expect(chunk.reload).to be_done
      expected_bytes = chunk.duration_seconds * Video::Transcriber::SAMPLE_RATE * Video::Transcriber::BYTES_PER_SAMPLE
      expect(pcm_sizes.first).to be_within(expected_bytes * 0.02).of(expected_bytes)
    end

    it "ties caption time to the audio's own first timestamp" do
      allow(transcriber).to receive(:transcribe_file).and_return(words([ "Hi.", 1.0, 1.5 ]))
      transcode, chunk = encode

      described_class.perform_now(chunk)

      Dir.mktmpdir do |dir|
        segment = File.join(dir, "seg.ts")
        video_storage.download("#{transcode.output_prefix}#{Video::Playlists::AUDIO_DIR}/#{Video.segment_name(0)}", segment)
        pts = Video::Captions.first_pts(segment)

        expect(pts).to be_positive
        expect(video_storage.read(subs_key(transcode, Video::Captions::FILE))).to include("X-TIMESTAMP-MAP=MPEGTS:#{pts},LOCAL:00:00:00.000")
      end
    end

    [ Video::TranscriptionError.new("Google 403: key not valid"), RuntimeError.new("something unexpected") ].each do |error|
      it "still finishes the audio, without captions, when transcription raises #{error.class}" do
        allow(transcriber).to receive(:transcribe_file).and_raise(error)
        transcode, chunk = encode

        described_class.perform_now(chunk)

        expect(chunk.reload).to be_done
        expect(transcode.reload.pieces_done).to eq(1)
        expect(video_storage.exist?(subs_key(transcode, Video::Playlists::INDEX))).to be(false)
      end
    end

    it "writes no captions when nobody speaks" do
      allow(transcriber).to receive(:transcribe_file).and_return([])
      transcode, chunk = encode

      described_class.perform_now(chunk)

      expect(chunk.reload).to be_done
      expect(video_storage.exist?(subs_key(transcode, Video::Playlists::INDEX))).to be(false)
    end

    it "queues the transcript-ready notification once captions are written" do
      allow(transcriber).to receive(:transcribe_file).and_return(words([ "Hi.", 1.0, 1.5 ]))
      transcode, chunk = encode

      expect { described_class.perform_now(chunk) }.to have_enqueued_job(NotifyTranscriptReadyJob).with(transcode)
    end

    it "does not queue a notification when nobody speaks" do
      allow(transcriber).to receive(:transcribe_file).and_return([])
      _transcode, chunk = encode

      expect { described_class.perform_now(chunk) }.not_to have_enqueued_job(NotifyTranscriptReadyJob)
    end
  end
end
