require "vips"
require "blurhash"

# Computes a Blurhash placeholder string from image bytes. Pure bytes-in,
# string-out — mirrors ImageNormalizer so it composes in the processing chain.
class BlurhashEncoder
  # Mastodon uses a 4x4 component grid for its placeholders.
  X_COMPONENTS = 4
  Y_COMPONENTS = 4

  # Blurhash only keeps a few low-frequency components, so a large image is
  # wasted work. Shrink to at most this dimension before encoding.
  ENCODE_SIZE = 100

  # @param input [String] image bytes
  # @return [String] a blurhash string
  def self.call(input)
    image = Vips::Image.thumbnail_buffer(input, ENCODE_SIZE, size: :down)
    image = image.flatten if image.has_alpha? # drop alpha -> RGB
    image = image.colourspace(:srgb).cast(:uchar)

    Blurhash.encode(image.width, image.height, image.to_a.flatten,
                    x_comp: X_COMPONENTS, y_comp: Y_COMPONENTS)
  end
end
