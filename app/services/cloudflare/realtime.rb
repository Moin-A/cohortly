# frozen_string_literal: true

module Cloudflare
  # Client for Cloudflare Realtime (SFU), used for live streaming. Rails makes
  # every call; the browser only ever sees SDP, never the app token.
  #
  #   Api::Base      HTTP to Cloudflare: auth header, timeouts, error checks
  #   Api::Session   the session endpoints (create, push/pull/close tracks, ...)
  #   Result::*      Cloudflare's answers, as read-only Data values
  #   ApiError       anything Cloudflare refused or couldn't answer
  #
  # The request and response shapes in spec/fixtures/cloudflare_realtime/ were
  # recorded from the real API.
  module Realtime
    # The app id and token from config.x.cloudflare_realtime
    # (config/initializers/cloudflare_realtime.rb).
    def self.configuration
      settings = Rails.configuration.x.cloudflare_realtime
      Configuration.new(app_id: settings.app_id, app_token: settings.app_token)
    end
  end
end
