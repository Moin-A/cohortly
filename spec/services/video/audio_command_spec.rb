# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::AudioCommand do
  def value_after(args, flag) = args[args.index(flag) + 1]

  it "encodes the whole audio track once as stereo AAC HLS" do
    args = described_class.build(input: "https://s3/src.mp4?sig", output_dir: "/tmp/out")

    expect(args).to include("-vn")
    expect(args).not_to include("-ss")
    expect(value_after(args, "-c:a")).to eq("aac")
    expect(value_after(args, "-ac")).to eq("2")
    expect(value_after(args, "-b:a")).to eq(Video::Renditions::AUDIO_BITRATE)
    expect(value_after(args, "-hls_time")).to eq(Video::SEGMENT_SECONDS.to_s)
    expect(value_after(args, "-hls_segment_filename")).to eq("/tmp/out/audio/#{Video::SEGMENT_PATTERN}")
    expect(args.last).to eq("/tmp/out/audio/index.m3u8")
  end

  it "extracts the whole audio as raw 16 kHz mono for transcription" do
    args = described_class.pcm(input: "https://s3/src.mp4?sig", output: "/tmp/out/audio.pcm")

    expect(args).to include("-vn")
    expect(value_after(args, "-i")).to eq("https://s3/src.mp4?sig")
    expect(value_after(args, "-ac")).to eq("1")
    expect(value_after(args, "-ar")).to eq(Video::Transcriber::SAMPLE_RATE.to_s)
    expect(value_after(args, "-f")).to eq("s16le")
    expect(args.last).to eq("/tmp/out/audio.pcm")
  end
end
