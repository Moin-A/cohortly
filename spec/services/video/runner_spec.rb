# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::Runner do
  it "returns stdout on success" do
    expect(described_class.run!(%w[ruby -e print(42)], timeout: 10)).to eq("42")
  end

  it "raises TranscodeError with the stderr tail on failure" do
    command = [ "ruby", "-e", "warn 'first'; warn 'boom'; exit 3" ]

    expect { described_class.run!(command, timeout: 10) }.to raise_error(Video::TranscodeError, /exited with 3.*boom/m)
  end

  it "kills the process and raises on timeout" do
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    expect { described_class.run!(%w[sleep 30], timeout: 0.3) }.to raise_error(Video::TranscodeError, /timed out/)
    expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 5
  end
end
