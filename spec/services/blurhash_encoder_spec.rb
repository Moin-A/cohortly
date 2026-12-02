require "rails_helper"
require "vips"

RSpec.describe BlurhashEncoder do
  describe ".call" do
    it "returns a decodable blurhash string for an image" do
      # A red image; encoding should yield a valid blurhash.
      image = (Vips::Image.black(200, 150) + [ 255, 0, 0 ]).cast(:uchar)
      bytes = image.jpegsave_buffer

      hash = described_class.call(bytes)

      expect(hash).to be_a(String)
      # A well-formed blurhash decodes back to its component grid.
      expect(Blurhash.components(hash)).to eq([ BlurhashEncoder::X_COMPONENTS, BlurhashEncoder::Y_COMPONENTS ])
    end
  end
end
