# frozen_string_literal: true

require "rails_helper"

# Error handling shared by every resource, exercised through Api::Session.
RSpec.describe Cloudflare::Realtime::Api::Base, :cloudflare_realtime do
  def api(client, configuration: realtime_configuration)
    Cloudflare::Realtime::Api::Session.new(configuration: configuration, client: client)
  end

  describe "the real HTTP request (no fake client)" do
    let(:sent) { [] }

    # Catches the request Net::HTTP would send, and answers like Cloudflare.
    before do
      connection = instance_double(Net::HTTP)
      allow(connection).to receive(:request) do |request|
        sent << request
        instance_double(Net::HTTPResponse, code: "201", body: '{"sessionId":"abc"}')
      end
      allow(Net::HTTP).to receive(:start) do |host, port, **options, &block|
        sent << { host:, port:, **options }
        block.call(connection)
      end
    end

    it "sends a JSON POST to the app's URL with the Bearer token, and parses the answer" do
      config = Cloudflare::Realtime::Configuration.new(app_id: "app123", app_token: "token123")
      result = Cloudflare::Realtime::Api::Session.new(configuration: config)
        .push_tracks("s1", offer_sdp: "v=0", tracks: [ { mid: "0", track_name: "video" } ])
      connection_options, request = sent

      expect(connection_options).to include(host: "rtc.live.cloudflare.com", port: 443, use_ssl: true,
                                            open_timeout: Globals::CLOUDFLARE_REALTIME_OPEN_TIMEOUT,
                                            read_timeout: Globals::CLOUDFLARE_REALTIME_READ_TIMEOUT)
      expect(request).to be_a(Net::HTTP::Post)
      expect(request.uri.to_s).to eq("#{Globals::CLOUDFLARE_REALTIME_BASE_URL}app123/sessions/s1/tracks/new")
      expect(request["Authorization"]).to eq("Bearer token123")
      expect(request["Content-Type"]).to eq("application/json")
      expect(JSON.parse(request.body)).to include("sessionDescription" => { "type" => "offer", "sdp" => "v=0" })
      expect(result).to be_a(Cloudflare::Realtime::Result::Tracks)
    end

    it "sends a GET without a body or content type" do
      Cloudflare::Realtime::Api::Session.new(configuration: realtime_configuration).show("s1")
      request = sent.last

      expect(request).to be_a(Net::HTTP::Get)
      expect(request.body).to be_nil
      expect(request["Content-Type"]).to be_nil
    end
  end

  it "turns a network failure into ApiError instead of crashing" do
    allow(Net::HTTP).to receive(:start).and_raise(Errno::ECONNREFUSED)
    expect {
      Cloudflare::Realtime::Api::Session.new(configuration: realtime_configuration).create
    }.to raise_error(Cloudflare::Realtime::ApiError, /ECONNREFUSED/)
  end

  it "raises ApiError when Cloudflare refuses the request" do
    client = ->(*) { [ 401, { "errorCode" => "Unauthorized" } ] }
    expect { api(client).create }.to raise_error(Cloudflare::Realtime::ApiError, /401.*Unauthorized/)
  end

  it "raises ApiError when one track fails, even though the request succeeded" do
    client = ->(*) { [ 200, { "tracks" => [ { "trackName" => "video", "errorCode" => "not_found", "errorDescription" => "Track not found" } ] } ] }
    expect {
      api(client).pull_tracks("s", from_session_id: "p", track_names: %w[video])
    }.to raise_error(Cloudflare::Realtime::ApiError, /video: Track not found/)
  end

  it "raises ApiError when Cloudflare can't be reached" do
    client = ->(*) { [ 0, { "errorDescription" => "Errno::ECONNREFUSED" } ] }
    expect { api(client).create }.to raise_error(Cloudflare::Realtime::ApiError, /ECONNREFUSED/)
  end

  it "raises NotConfigured, an ApiError, without calling Cloudflare when the app id or token is missing" do
    client = ->(*) { raise "should not be called" }
    unconfigured = Cloudflare::Realtime::Configuration.new(app_id: nil, app_token: "")

    expect { api(client, configuration: unconfigured).create }.to raise_error(Cloudflare::Realtime::NotConfigured)
    expect(Cloudflare::Realtime::NotConfigured.ancestors).to include(Cloudflare::Realtime::ApiError)
  end
end
