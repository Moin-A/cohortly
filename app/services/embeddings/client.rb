# frozen_string_literal: true

require "json"
require "net/http"

module Embeddings
  # Talks to the embeddings service (embeddings-service/) over the internal
  # network. Rails checks cohort access first (TranscriptSearch); this only
  # makes the call. Tests swap .default for FakeEmbeddings.
  class Client
    # Failures that mean the service gave no usable answer: the network
    # broke, it timed out, or the reply wasn't JSON.
    NO_ANSWER = [ SystemCallError, IOError, SocketError, Timeout::Error, OpenSSL::SSL::SSLError, JSON::ParserError ].freeze

    attr_accessor :url

    def self.default
      new(url: ENV.fetch("EMBEDDINGS_URL", "http://localhost:8100"))
    end

    def initialize(url:)
      @url = url
    end

    # The service's answer, from this recording and these assignments (by their
    # activity's id): { "answer" => ..., "sources" => [{ "text", "start",
    # "end", ... }] }. The user's access token goes along, because the service
    # checks who is asking too. Raises Error when there's no usable answer.
    def search(media_file_id, query, user:, activity_ids: [])
      uri = URI("#{url.chomp('/')}/media_files/#{Integer(media_file_id)}/search")
      request = Net::HTTP::Post.new(uri)
      request["Content-Type"] = "application/json"
      request["Authorization"] = "Bearer #{AccessToken.encode(user)}"
      request.body = { query:, activity_ids: }.to_json

      response = Net::HTTP.start(uri.host, uri.port, use_ssl: uri.scheme == "https",
                                 open_timeout: Globals::EMBEDDINGS_OPEN_TIMEOUT,
                                 read_timeout: Globals::EMBEDDINGS_READ_TIMEOUT) do |http|
        http.request(request)
      end
      raise Error, "embeddings search answered #{response.code}" unless response.is_a?(Net::HTTPSuccess)

      JSON.parse(response.body)
    rescue *NO_ANSWER => e
      raise Error, "embeddings search failed: #{e.class}: #{e.message}"
    end
  end
end
