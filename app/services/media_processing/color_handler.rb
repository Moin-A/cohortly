module MediaProcessing

 class ColorHandler < BaseHandler


   def handle(context)
      image = Vips::Image.new_from_buffer(context.bytes, "").colourspace(:srgb)
      image = image.flatten if image.has_alpha?
      r, g, b = image.thumbnail_image(1).getpoint(0, 0).map(&:round)
      context.background_color = format("#%02x%02x%02x", r, g, b)
      super                                   # ← continue the chain
   end
     
 end

end
