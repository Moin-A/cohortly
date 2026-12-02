module MediaProcessing
  # Shared object that flows down the handler chain. Each handler reads and
  # writes it: bytes start as the raw upload and are replaced by the normalized
  # version; blurhash is filled in from those normalized bytes.
  class Context
    attr_accessor :bytes, :blurhash, :width, :height, :background_color

    def initialize(bytes:)
      @bytes = bytes
    end
  end
end
