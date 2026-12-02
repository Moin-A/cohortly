require "rails_helper"
require "vips"

RSpec.describe "MediaProcessing image pipeline" do
  it "normalizes the bytes and computes a blurhash" do
    oversized = Vips::Image.black(4000, 3000).jpegsave_buffer # 12 MP
    context = MediaProcessing::Context.new(bytes: oversized)

    MediaProcessing.image_pipeline.handle(context)

    # Normalize step: bytes are now within the pixel budget.
    image = Vips::Image.new_from_buffer(context.bytes, "")
    expect(image.width * image.height).to be <= ImageNormalizer::PIXEL_BUDGET

    # Blurhash step: computed from the normalized bytes.
    expect(Blurhash.components(context.blurhash)).to eq([ 4, 4 ])
  end
end
