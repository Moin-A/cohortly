# frozen_string_literal: true

module Cloudflare
  module Realtime
    # Where and how to reach Cloudflare Realtime. The URL and timeouts default
    # to the values in Globals.
    Configuration = Data.define(:app_id, :app_token, :base_url, :open_timeout, :read_timeout) do
      def initialize(app_id:, app_token:,
                     base_url: Globals::CLOUDFLARE_REALTIME_BASE_URL,
                     open_timeout: Globals::CLOUDFLARE_REALTIME_OPEN_TIMEOUT,
                     read_timeout: Globals::CLOUDFLARE_REALTIME_READ_TIMEOUT)
        super
      end

      def configured?
        app_id.present? && app_token.present?
      end

      # The full address of an API path, e.g. "/sessions/new".
      def url(path)
        URI("#{base_url}#{app_id}#{path}")
      end

      # The Authorization header value for every request.
      def authorization
        "Bearer #{app_token}"
      end

      # Keeps the token out of logs and error pages.
      def inspect
        "#<#{self.class.name} app_id=#{app_id.inspect} app_token=#{app_token.present? ? '[FILTERED]' : 'nil'}>"
      end
      alias_method :to_s, :inspect
    end
  end
end
