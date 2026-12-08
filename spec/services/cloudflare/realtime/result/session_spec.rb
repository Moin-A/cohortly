# frozen_string_literal: true

require "rails_helper"

RSpec.describe Cloudflare::Realtime::Result::Session do
  def track(location:, status:)
    { "location" => location, "trackName" => "video", "mid" => "0", "status" => status }
  end

  describe "#publishing?" do
    it "is true while every pushed track is active" do
      expect(described_class.from({ "tracks" => [ track(location: "local", status: "active") ] })).to be_publishing
    end

    it "is false once any pushed track stops" do
      body = { "tracks" => [ track(location: "local", status: "active"), track(location: "local", status: "inactive") ] }
      expect(described_class.from(body)).not_to be_publishing
    end

    it "is false for a session that pushed nothing" do
      expect(described_class.from({ "tracks" => [] })).not_to be_publishing
      expect(described_class.from({ "tracks" => [ track(location: "remote", status: "active") ] })).not_to be_publishing
    end
  end

  it "prefers Cloudflare's session id, falling back to the one asked about" do
    expect(described_class.from({ "sessionId" => "from-cloudflare" }, session_id: "asked").session_id).to eq("from-cloudflare")
    expect(described_class.from({}, session_id: "asked").session_id).to eq("asked")
  end
end
