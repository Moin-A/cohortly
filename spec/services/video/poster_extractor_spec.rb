# frozen_string_literal: true

require "rails_helper"
require "vips"

RSpec.describe Video::PosterExtractor do
  def decode(bytes) = Vips::Image.new_from_buffer(bytes, "")

  it "returns an upright JPEG at the display size" do
    image = decode(described_class.call(VideoClips.path(:portrait), duration: VideoClips::SECONDS))

    expect([ image.width, image.height ]).to eq(VideoClips::SIZES[:portrait].values_at(:width, :height))
  end

  it "falls back to the first frame past the end, and works on a 1-second clip" do
    expect(described_class.call(VideoClips.path(:short), duration: VideoClips::SHORT_SECONDS * 100)).not_to be_empty
    expect(described_class.call(VideoClips.path(:short), duration: VideoClips::SHORT_SECONDS)).not_to be_empty
  end

  it "raises TranscodeError when no frame can be read" do
    expect { described_class.call(VideoClips.path(:not_video), duration: 1.0) }.to raise_error(Video::TranscodeError)
  end
end
