module MediaProcessing
  # Computes a blurhash from the (already normalized) context bytes, then
  # continues the chain.
  class BlurhashHandler < BaseHandler
    def handle(context)
      context.blurhash = BlurhashEncoder.call(context.bytes)
      super
    end
  end
end
