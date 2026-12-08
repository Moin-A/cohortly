# frozen_string_literal: true

module Cloudflare
  module Realtime
    # The app id or token isn't set, so no request was sent.
    class NotConfigured < ApiError; end
  end
end
