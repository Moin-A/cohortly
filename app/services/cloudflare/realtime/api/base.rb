# frozen_string_literal: true

require "json"
require "net/http"

module Cloudflare
  module Realtime
    module Api
      # HTTP to Cloudflare Realtime, shared by every resource: the URL, the
      # Bearer token, JSON, timeouts, and turning failures into ApiError.
      # Subclasses only name their endpoints (get/post/put) and wrap answers.
      class Base
        # The Net::HTTP request class for each verb the subclasses send.
        VERBS = { get: Net::HTTP::Get, post: Net::HTTP::Post, put: Net::HTTP::Put }.freeze

        # Failures that mean Cloudflare gave no usable answer: the network
        # broke, it timed out, or the reply wasn't JSON.
        NO_ANSWER = [ SystemCallError, IOError, SocketError, Timeout::Error, OpenSSL::SSL::SSLError, JSON::ParserError ].freeze

        # client: anything that takes (method, path, body) and returns
        # [status, parsed_json]. Real use sends HTTP (#http); tests pass a
        # fake, so nothing reaches Cloudflare.
        def initialize(configuration: Realtime.configuration, client: nil)
          @configuration = configuration
          @client = client || method(:http)
        end

        private

        attr_reader :configuration

        def get(path) = request(:get, path)
        def post(path, body = nil) = request(:post, path, body)
        def put(path, body) = request(:put, path, body)

        # Every call goes through here. Cloudflare can answer 200 and still
        # fail a single track, so the tracks are checked too.
        def request(method, path, body = nil)
          raise NotConfigured, "Cloudflare Realtime app id and token are not set" unless configuration.configured?

          status, json = @client.call(method, path, body)
          raise ApiError, "Cloudflare #{method.upcase} #{path} failed (#{status}): #{error_message(json)}" unless (200..299).cover?(status)

          failed = Array(json["tracks"]).find { |t| t["errorCode"] }
          raise ApiError, "Cloudflare track #{failed['trackName'] || failed['mid']}: #{failed['errorDescription'] || failed['errorCode']}" if failed

          json
        end

        # The most useful text in Cloudflare's error answer, for the exception message.
        def error_message(json)
          return "no response" unless json.is_a?(Hash) # e.g. an HTML error page

          json["errorDescription"].presence || # readable, e.g. "Track not found"
            json["errorCode"].presence ||      # short, e.g. "Unauthorized"
            json.to_s.truncate(200)            # anything else, cut short
        end

        # Sends one request and returns [status, parsed_json]. When Cloudflare
        # gives no usable answer, the status is 0.
        def http(verb, path, body)
          response = send_request(build_request(verb, path, body))
          [ response.code.to_i, parse_json(response.body) ]
        rescue *NO_ANSWER => e
          [ 0, { "errorDescription" => e.class.name } ]
        end

        def send_request(request)
          Net::HTTP.start(
            request.uri.host,
            request.uri.port,
            use_ssl: true,
            **timeouts
          ) do |connection|
            connection.request(request)
          end
        end

        def timeouts
          { open_timeout: configuration.open_timeout, read_timeout: configuration.read_timeout }
        end

        # Cloudflare's empty answers (e.g. to renegotiate) become {}.
        def parse_json(text) = text.present? ? JSON.parse(text) : {}

        # A ready-to-send request for this API path: the right Net::HTTP class
        # for the verb, the token, and the body as JSON when there is one.
        def build_request(verb, path, body = nil)
          request = VERBS.fetch(verb).new(request_url(path), request_headers(body))
          request.body = JSON.generate(body) if body
          request
        end

        # Every request carries the token; one with a body says it's JSON.
        def request_headers(body)
          headers = { "Authorization" => configuration.authorization }
          headers["Content-Type"] = "application/json" if body
          headers
        end

        # The full address of an API path, e.g. "/sessions/new".
        def request_url(path) = configuration.url(path)
      end
    end
  end
end
