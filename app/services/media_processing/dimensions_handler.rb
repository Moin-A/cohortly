require "vips"

module MediaProcessing
  # Records the pixel dimensions of the (normalized) context image, then
  # continues the chain.
  class DimensionsHandler < BaseHandler
    def handle(context)
      image = Vips::Image.new_from_buffer(context.bytes, "")
      context.width = image.width
      context.height = image.height
      super
    end
  end
end
