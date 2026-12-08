# frozen_string_literal: true

module Cloudflare
  module Realtime
    # Cloudflare refused a request, couldn't be reached, or answered with an
    # error for one of the tracks. Rescue this to catch every Realtime failure.
    class ApiError < StandardError; end
  end
end
