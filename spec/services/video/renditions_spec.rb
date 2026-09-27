# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::Renditions do
  def probe(width, height) = Video::Probe::Result.new(duration: 10.0, width:, height:, audio: true, format_name: "mov")

  let(:top) { described_class::LADDER.first }
  let(:bottom) { described_class::LADDER.last }

  it "returns the ladder for a 1080p source, and for portrait 1080x1920 too (short side)" do
    expect(described_class.for_probe(probe(1920, 1080)).map(&:name)).to eq(%w[1080p 720p])
    expect(described_class.for_probe(probe(1080, 1920)).map(&:name)).to eq(%w[1080p 720p])
  end

  it "never upscales" do
    expect(described_class.for_probe(probe(1280, 720)).map(&:name)).to eq(%w[720p])
  end

  it "uses the short side rounded down to even below the ladder" do
    renditions = described_class.for_probe(probe(853, 479))

    expect(renditions.map(&:short_side)).to eq([ 478 ])
    expect(renditions.first.bitrate).to eq(bottom.bitrate)
  end

  it "scales landscape by height and portrait by width" do
    expect(described_class.scale(top, probe(1920, 1080))).to eq("-2:1080")
    expect(described_class.scale(top, probe(1080, 1920))).to eq("1080:-2")
  end

  it "computes the output resolution the way ffmpeg's -2 does (nearest even)" do
    expect(described_class.resolution(bottom, probe(1920, 1080))).to eq("1280x720")
    expect(described_class.resolution(bottom, probe(1080, 1920))).to eq("720x1280")
    expect(described_class.resolution(described_class.for_probe(probe(853, 479)).first, probe(853, 479))).to eq("852x478")
  end

  it "exposes bitrates in bits per second" do
    expect(top.bitrate_bps).to eq(5_000_000)
  end
end
