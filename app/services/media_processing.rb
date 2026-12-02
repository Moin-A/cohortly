module MediaProcessing
  # Builds the image handler chain and returns its head. Order matters:
  # normalize first, so blurhash is computed from the normalized bytes.
  def self.image_pipeline
    head = NormalizeHandler.new
    head.next_handler(BlurhashHandler.new)
        .next_handler(DimensionsHandler.new)
        .next_handler(ColorHandler.new)
    head
  end
end
