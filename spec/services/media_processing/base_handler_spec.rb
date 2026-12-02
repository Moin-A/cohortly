require "rails_helper"

RSpec.describe MediaProcessing::BaseHandler do
  # A handler that records that it ran, then continues the chain via super.
  let(:recording_handler) do
    Class.new(described_class) do
      def handle(context)
        context << self.class.tag
        super
      end
      def self.tag = name
    end
  end

  it "runs every handler in the chain when each calls super" do
    first = Class.new(recording_handler) { def self.tag = :first }.new
    second = Class.new(recording_handler) { def self.tag = :second }.new

    first.next_handler(second)
    context = []
    first.handle(context)

    expect(context).to eq(%i[first second])
  end

  it "next_handler returns the passed handler so wiring can be chained" do
    a = described_class.new
    b = described_class.new

    expect(a.next_handler(b)).to be(b)
  end
end
