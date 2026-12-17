# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::ChunkCommand do
  def probe(width: 1920, height: 1080) = Video::Probe::Result.new(duration: 300.0, width:, height:, audio: true, format_name: "mov")
  def value_after(args, flag) = args[args.index(flag) + 1]

  let(:start) { Video::SEGMENT_SECONDS * 20 }
  let(:length) { Video::SEGMENT_SECONDS * 10 }

  def build(encoder: "libx264", threads: nil, **probe_args)
    described_class.build(input: "https://s3/src.mp4?sig", output_dir: "/tmp/out", start:, duration: length,
                          encoder:, probe: probe(**probe_args), threads:)
  end

  it "seeks the input to its slice and stays silent (audio is separate)" do
    args = build

    expect(args.index("-ss")).to be < args.index("-i")
    expect(value_after(args, "-ss")).to eq(start.to_s)
    expect(value_after(args, "-i")).to eq("https://s3/src.mp4?sig")
    expect(args).to include("-an")
    expect(args).not_to include("-c:a")
  end

  it "cuts the slice frame-exactly: trims at its end and never duplicates frames to fill time" do
    args = build

    expect(value_after(args, "-filter_complex")).to start_with("[0:v]trim=end=#{length},")
    expect(value_after(args, "-fps_mode")).to eq("passthrough")
    # A browser timestamp like 59.999 must not round up into the next slice.
    expect(value_after(args, "-enc_time_base:v")).to eq("demux")
    expect(value_after(args, "-t").to_f).to be > length
  end

  it "keeps timestamps and segment numbers continuous across slices" do
    args = build

    expect(value_after(args, "-output_ts_offset")).to eq(start.to_s)
    expect(value_after(args, "-start_number")).to eq((start / Video::SEGMENT_SECONDS).to_s)
    expect(value_after(args, "-force_key_frames")).to eq("expr:gte(t,n_forced*#{Video::SEGMENT_SECONDS})")
    expect(value_after(args, "-hls_time")).to eq(described_class::CUT_AFTER_SECONDS.to_s)
  end

  it "writes one video-only variant per rendition" do
    args = build

    expect(value_after(args, "-filter_complex"))
      .to eq("[0:v]trim=end=#{length},split=2[s0][s1];[s0]scale=-2:1080[v0];[s1]scale=-2:720[v1]")
    expect(value_after(args, "-var_stream_map")).to eq("v:0,name:1080p v:1,name:720p")
    expect(value_after(args, "-hls_segment_filename")).to eq("/tmp/out/stream_%v/#{Video::SEGMENT_PATTERN}")
    expect(args.last).to eq("/tmp/out/stream_%v/index.m3u8")
  end

  it "scales portrait by width" do
    expect(value_after(build(width: 1080, height: 1920), "-filter_complex")).to include("scale=1080:-2")
  end

  it "adds hardware decoding only for hardware encoders, before -i" do
    args = build(encoder: "h264_videotoolbox")

    expect(value_after(args, "-hwaccel")).to eq("videotoolbox")
    expect(args.index("-hwaccel")).to be < args.index("-i")
    expect(build(encoder: "libx264")).not_to include("-hwaccel")
  end

  it "passes -threads only when configured" do
    expect(value_after(build(threads: 8), "-threads")).to eq("8")
    expect(build).not_to include("-threads")
  end

  # These run ffmpeg. A real camera's frames are unevenly spaced, and Chrome's
  # recordings then say each one lasts 1 ms.
  describe "with a browser's recording" do
    around { |example| Dir.mktmpdir { |dir| (@dir = dir) && example.run } }

    def segment_durations(start:, duration:)
      source = File.join(@dir, "camera.mkv")
      Video::Runner.run!([ "ffmpeg", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc2=s=160x90:r=30",
                           "-t", (start + duration + 1).to_s, "-vf", "settb=1/1000,setpts='N*33.3333+mod(N*7,5)'",
                           "-fps_mode", "passthrough", "-enc_time_base", "1/1000", "-c:v", "libvpx",
                           "-deadline", "realtime", "-bsf:v", "setts=duration=1", source ], timeout: 1.minute)
      Video::Runner.run!(described_class.build(input: source, output_dir: @dir, start:, duration:, encoder: "libx264",
                                               probe: probe(width: 160, height: 90)), timeout: 1.minute)
      Video::Playlists.durations(File.read(File.join(@dir, "stream_90p", Video::Playlists::INDEX)))
    end

    it "gives every segment its real length, the last one too" do
      expect(segment_durations(start: 0, duration: Video::SEGMENT_SECONDS * 2))
        .to match([ be_within(0.1).of(Video::SEGMENT_SECONDS) ] * 2)
    end

    # Here the slice's first frame is a little late, so later cuts are due a
    # few milliseconds "too early".
    it "makes every cut in a slice from the middle" do
      expect(segment_durations(start: 60, duration: 60)).to match([ be_within(0.1).of(Video::SEGMENT_SECONDS) ] * 10)
    end
  end
end
