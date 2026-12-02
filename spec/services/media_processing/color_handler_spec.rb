require "rails_helper"
require "vips"

RSpec.describe MediaProcessing::ColorHandler do
 it "records the background color of the context image" do
   bytes = (Vips::Image.black(50, 50) + [ 255, 0, 0 ]).cast(:uchar).pngsave_buffer  # known: red
   context = MediaProcessing::Context.new(bytes: bytes)

   described_class.new.handle(context)
   expect(context.background_color).to eq("#ff0000")
 end
end
