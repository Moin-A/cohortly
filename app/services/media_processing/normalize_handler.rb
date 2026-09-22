module MediaProcessing
  # Replaces the context bytes with the normalized image, then continues.
  class NormalizeHandler < BaseHandler
    def handle(context)
      context.bytes = ImageNormalizer.call(context.bytes)
      super
    end
  end
end
