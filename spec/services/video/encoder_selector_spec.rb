# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::EncoderSelector do
  after { described_class.reset! }

  it "prefers the first usable encoder in PREFERENCE order" do
    selector = described_class.new(override: nil)
    allow(selector).to receive(:usable?) { |encoder| encoder != described_class::PREFERENCE.first }

    expect(selector.call).to eq(described_class::PREFERENCE.second)
  end

  it "falls back to libx264 when nothing tests usable" do
    selector = described_class.new(override: nil)
    allow(selector).to receive(:usable?).and_return(false)

    expect(selector.call).to eq("libx264")
  end

  it "uses the override without testing anything" do
    selector = described_class.new(override: "libx264")
    allow(selector).to receive(:usable?)

    expect(selector.call).to eq("libx264")
    expect(selector).not_to have_received(:usable?)
  end

  it "really test-encodes" do
    selector = described_class.new(override: nil)

    expect(selector.usable?("libx264")).to be(true)
    expect(selector.usable?("not_an_encoder")).to be(false)
  end
end
