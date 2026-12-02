module MediaProcessing
  # Base of a super-based Chain of Responsibility. Each concrete handler does
  # its work then calls `super`, which advances to the next handler. Because
  # every handler continues (rather than stopping on a match), all applicable
  # steps run and each contributes to the shared context.
  class BaseHandler
    # Sets the next handler and returns it, so wiring can be chained:
    #   normalize.next_handler(blurhash).next_handler(colors)
    def next_handler(handler)
      @next_handler = handler
      handler
    end

    # Concrete handlers override this, then call `super` to continue the chain.
    def handle(context)
      @next_handler&.handle(context)
    end
  end
end
