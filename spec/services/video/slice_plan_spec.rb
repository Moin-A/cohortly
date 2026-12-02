# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::SlicePlan do
  let(:slice) { Video::SEGMENT_SECONDS * 10 }

  it "cuts fixed-length slices with a shorter last one" do
    slices = described_class.call(duration: slice * 2 + 20.5, slice_seconds: slice)

    expect(slices).to eq([ [ 0, slice ], [ slice, slice ], [ slice * 2, 20.5 ] ])
  end

  it "returns one slice for a video shorter than a slice" do
    expect(described_class.call(duration: 2.5, slice_seconds: slice)).to eq([ [ 0, 2.5 ] ])
  end

  it "merges a tail shorter than MIN_TAIL_SECONDS into the previous slice" do
    tail = described_class::MIN_TAIL_SECONDS / 2.0
    slices = described_class.call(duration: slice * 2 + tail, slice_seconds: slice)

    expect(slices).to eq([ [ 0, slice ], [ slice, slice + tail ] ])
  end

  it "does not add an empty slice when the duration is an exact multiple" do
    expect(described_class.call(duration: slice * 2, slice_seconds: slice).size).to eq(2)
  end

  it "rejects a slice length that isn't a multiple of the segment length" do
    expect { described_class.call(duration: 100, slice_seconds: Video::SEGMENT_SECONDS + 1) }
      .to raise_error(ArgumentError)
  end

  it "counts segments per slice" do
    expect(described_class.segment_count(slice)).to eq(slice / Video::SEGMENT_SECONDS)
    expect(described_class.segment_count(20.5)).to eq(4)
    expect(described_class.segment_count(slice + 0.5)).to eq(slice / Video::SEGMENT_SECONDS + 1)
  end
end
