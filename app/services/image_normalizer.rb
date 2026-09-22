require "vips"

# Normalizes a raw image upload the way Mastodon does: caps the pixel count,
# converts to a broadly-compatible format, strips EXIF/ICC metadata, and
# re-encodes at a fixed quality. Pure bytes-in, bytes-out — no DB, no Active
# Storage — so it is trivial to test and reusable from a model or a job.
class ImageNormalizer
  # Mastodon's `original` budget: 8,294,400 px (~3840x2160), aspect preserved.
  PIXEL_BUDGET = 8_294_400

  # JPEG quality for the re-encoded output.
  QUALITY = 90

  # @param input [String] raw image bytes
  # @return [String] normalized JPEG bytes
  def self.call(input)
    image = Vips::Image.new_from_buffer(input, "")
    image = downsize_to_budget(image)
    # strip: true drops EXIF (incl. GPS) and ICC; Q fixes the quality.
    image.jpegsave_buffer(Q: QUALITY, strip: true)
  end

  # Scales the image down so width * height <= PIXEL_BUDGET, keeping aspect
  # ratio. Images already within budget are returned untouched.
  def self.downsize_to_budget(image)
    pixels = image.width * image.height
    return image if pixels <= PIXEL_BUDGET

    scale = Math.sqrt(PIXEL_BUDGET.to_f / pixels)
    target_width = (image.width * scale).floor
    image.thumbnail_image(target_width, size: :down)
  end
  private_class_method :downsize_to_budget
end
