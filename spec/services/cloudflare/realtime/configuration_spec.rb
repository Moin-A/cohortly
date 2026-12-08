# frozen_string_literal: true

require "rails_helper"

RSpec.describe Cloudflare::Realtime::Configuration do
  it "uses the URL and timeouts from Globals unless told otherwise" do
    config = described_class.new(app_id: "app", app_token: "token")

    expect(config.base_url).to eq(Globals::CLOUDFLARE_REALTIME_BASE_URL)
    expect(config.open_timeout).to eq(Globals::CLOUDFLARE_REALTIME_OPEN_TIMEOUT)
    expect(config.read_timeout).to eq(Globals::CLOUDFLARE_REALTIME_READ_TIMEOUT)
  end

  it "is configured only with both an app id and a token" do
    expect(described_class.new(app_id: "app", app_token: "token")).to be_configured
    expect(described_class.new(app_id: "app", app_token: nil)).not_to be_configured
    expect(described_class.new(app_id: "", app_token: "token")).not_to be_configured
  end

  it "builds the full address of an API path from the base URL and app id" do
    config = described_class.new(app_id: "app123", app_token: "token")

    expect(config.url("/sessions/new")).to eq(URI("#{Globals::CLOUDFLARE_REALTIME_BASE_URL}app123/sessions/new"))
  end

  it "sends the token as a Bearer token" do
    expect(described_class.new(app_id: "app", app_token: "token123").authorization).to eq("Bearer token123")
  end

  it "never shows the token when inspected or logged" do
    config = described_class.new(app_id: "app", app_token: "s3cret-token")

    expect(config.inspect).not_to include("s3cret-token")
    expect(config.to_s).not_to include("s3cret-token")
    expect(config.inspect).to include("[FILTERED]")
  end

  it "reads the app id and token from Rails config" do
    settings = Rails.configuration.x.cloudflare_realtime
    allow(settings).to receive_messages(app_id: "from-config", app_token: "config-token")

    expect(Cloudflare::Realtime.configuration).to have_attributes(app_id: "from-config", app_token: "config-token")
  end
end
