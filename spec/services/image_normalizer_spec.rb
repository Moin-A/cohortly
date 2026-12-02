require "rails_helper"
require "vips"

RSpec.describe ImageNormalizer do
  # Generate JPEG bytes at given pixel dimensions, so tests need no fixtures.
  def jpeg_of(width, height)
    Vips::Image.black(width, height).jpegsave_buffer
  end

  describe ".call" do
    it "downsizes an image larger than the pixel budget" do
      oversized = jpeg_of(4000, 3000) # 12 MP, over the 8.29 MP budget

      normalized = described_class.call(oversized)

      image = Vips::Image.new_from_buffer(normalized, "")
      expect(image.width * image.height).to be <= ImageNormalizer::PIXEL_BUDGET
    end

    it "strips EXIF metadata from the output" do
      # A JPEG saved by vips carries EXIF fields (orientation, resolution, ...).
      with_exif = jpeg_of(300, 200)
      expect(exif_fields(with_exif)).not_to be_empty # sanity: input has EXIF

      normalized = described_class.call(with_exif)

      expect(exif_fields(normalized)).to be_empty
    end

    it "converts a HEIC image to JPEG" do
      heic = Vips::Image.black(300, 200).heifsave_buffer
      expect(loader_of(heic)).to match(/heif/) # sanity: input really is HEIC

      normalized = described_class.call(heic)

      expect(loader_of(normalized)).to match(/jpeg/)
    end
  end

  def loader_of(bytes)
    Vips::Image.new_from_buffer(bytes, "").get("vips-loader")
  end

  def exif_fields(bytes)
    Vips::Image.new_from_buffer(bytes, "").get_fields.grep(/^exif/)
  end
end
