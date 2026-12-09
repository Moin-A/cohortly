# frozen_string_literal: true

# Calls recorded from the real Cloudflare Realtime API
# (spec/fixtures/cloudflare_realtime/, IP addresses and ICE secrets removed).
module CloudflareRealtimeRecordings
  def recording(name)
    JSON.parse(Rails.root.join("spec/fixtures/cloudflare_realtime/#{name}.json").read)
  end

  # A client that expects exactly the recorded request and replies with the
  # recorded response.
  def replaying(name)
    rec = recording(name)
    lambda do |method, path, body|
      expect(method.to_s.upcase).to eq(rec.dig("request", "method"))
      expect(path).to eq(rec.dig("request", "path"))
      expect(body && JSON.parse(JSON.generate(body))).to eq(rec.dig("request", "body"))
      [ rec.dig("response", "status"), rec.dig("response", "body") ]
    end
  end

  # A client that replays several recordings, one per call, in this order,
  # and fails if a call is made after the last one.
  def replaying_in_order(*names)
    steps = names.map { |name| replaying(name) }
    lambda do |method, path, body|
      step = steps.shift
      raise "unexpected Cloudflare call: #{method.upcase} #{path}" unless step

      step.call(method, path, body)
    end
  end

  def realtime_configuration
    Cloudflare::Realtime::Configuration.new(app_id: "app", app_token: "token")
  end

  def session_id_in(name)
    recording(name).dig("request", "path")[%r{/sessions/(\h+)}, 1]
  end
end

RSpec.configure do |config|
  config.include CloudflareRealtimeRecordings, :cloudflare_realtime
end
