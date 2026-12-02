require "rails_helper"
require "vips"

RSpec.describe MediaProcessing::DimensionsHandler do
  it "records the width and height of the context image onto the context" do
    bytes = Vips::Image.black(320, 240).jpegsave_buffer
    context = MediaProcessing::Context.new(bytes: bytes)

    described_class.new.handle(context)

    expect(context.width).to eq(320)
    expect(context.height).to eq(240)
  end

  it "continues the chain via super" do
    bytes = Vips::Image.black(10, 10).jpegsave_buffer
    context = MediaProcessing::Context.new(bytes: bytes)
    tail = instance_spy(MediaProcessing::BaseHandler)

    handler = described_class.new
    handler.next_handler(tail)
    handler.handle(context)

    expect(tail).to have_received(:handle).with(context)
  end
end
