# frozen_string_literal: true

require "base64"
require "json"
require "net/http"

module Video
  # Speech-to-text for captions, using Google's synchronous recognize API. That
  # mode rejects audio over 60 s, so the audio (raw 16 kHz mono PCM from
  # AudioCommand.pcm) is cut into PIECE_SECONDS pieces and sent CONCURRENCY at a
  # time; each word's time is moved onto the whole file's timeline.
  #
  # A piece that keeps failing (busy server, network) is left out. A rejected
  # request (bad key, bad language) stops everything at once.
  class Transcriber
    Word = Data.define(:text, :start, :stop)

    ENDPOINT = URI("https://speech.googleapis.com/v1/speech:recognize")
    SAMPLE_RATE = 16_000
    BYTES_PER_SAMPLE = 2 # 16-bit samples
    PIECE_SECONDS = 54 # under Google's 60 s limit, with room for cuts landing slightly long
    CONCURRENCY = 8
    ATTEMPTS = 3
    BACKOFF_SECONDS = 2
    READ_TIMEOUT = 60
    RETRYABLE_STATUSES = [ 0, 429, 500, 502, 503, 504 ].freeze # 0: the request got no answer at all

    class PieceFailed < StandardError; end

    def self.default
      settings = Rails.configuration.x.transcription
      new(api_key: settings.api_key, language: settings.language, model: settings.model)
    end

    # client: anything that takes the request body and returns [status, parsed_json];
    # tests pass a fake, so nothing reaches Google.
    def initialize(api_key:, language:, model:, client: nil, sleeper: ->(seconds) { sleep(seconds) })
      @api_key = api_key
      @language = language
      @model = model
      @client = client || method(:post)
      @sleeper = sleeper
    end

    # Raw 16 kHz mono 16-bit PCM file → words, timed from the start of the file.
    def transcribe_file(path)
      piece_bytes = SAMPLE_RATE * BYTES_PER_SAMPLE * PIECE_SECONDS
      piece_count = (File.size(path) / piece_bytes.to_f).ceil

      words_by_piece = in_parallel(piece_count) { |index| words_for(path, index, piece_bytes) }
      words_by_piece.flatten.sort_by(&:start)
    end

    private

    # Runs indices 0...count through the block, CONCURRENCY at a time, and
    # returns one result per index, in order. A TranscriptionError from any
    # index stops every thread and is re-raised; a piece that only failed
    # itself (PieceFailed, handled in words_for) just contributes no words.
    def in_parallel(count)
      pending = Queue.new
      count.times { |index| pending << index }
      results = Array.new(count) { [] }
      fatal = nil

      threads = Array.new([ CONCURRENCY, count ].min) do
        Thread.new do
          Thread.current.report_on_exception = false
          while !fatal && (index = next_index(pending))
            begin
              results[index] = yield(index)
            rescue TranscriptionError => error
              fatal ||= error
            end
          end
        end
      end
      threads.each(&:join)

      raise fatal if fatal

      results
    end

    def next_index(pending)
      pending.pop(true)
    rescue ThreadError
      nil
    end

    def words_for(path, index, piece_bytes)
      offset = index * PIECE_SECONDS
      json = recognize(request_body(read_piece(path, index, piece_bytes)))
      raw_words = Array(json["results"]).flat_map { |result| result.dig("alternatives", 0, "words") || [] }

      raw_words.map { |word| to_word(word, offset) }
    rescue PieceFailed => error
      Rails.logger.warn("Captions: left out piece #{index} (#{PIECE_SECONDS}s each): #{error.message}")
      []
    end

    def read_piece(path, index, piece_bytes)
      File.open(path, "rb") do |file|
        file.seek(index * piece_bytes)
        file.read(piece_bytes)
      end
    end

    def to_word(json_word, offset)
      Word.new(text: json_word["word"], start: offset + json_word["startTime"].to_f, stop: offset + json_word["endTime"].to_f)
    end

    def request_body(pcm)
      {
        config: { encoding: "LINEAR16", sampleRateHertz: SAMPLE_RATE, languageCode: @language, model: @model,
                  enableWordTimeOffsets: true, enableAutomaticPunctuation: true },
        audio: { content: Base64.strict_encode64(pcm) }
      }
    end

    def recognize(body)
      ATTEMPTS.times do |attempt|
        status, json = @client.call(body)
        return json if status == 200

        unless RETRYABLE_STATUSES.include?(status)
          raise TranscriptionError, "Google #{status}: #{json.dig('error', 'message')}"
        end

        @sleeper.call(BACKOFF_SECONDS**(attempt + 1)) if attempt < ATTEMPTS - 1
      end
      raise PieceFailed, "no usable answer after #{ATTEMPTS} tries"
    end

    # The key travels in a header, never in the URL, so it can't end up in logs or error messages.
    def post(body)
      response = Net::HTTP.start(ENDPOINT.host, ENDPOINT.port, use_ssl: true, read_timeout: READ_TIMEOUT) do |http|
        http.post(ENDPOINT.path, JSON.generate(body), "Content-Type" => "application/json", "X-Goog-Api-Key" => @api_key)
      end
      [ response.code.to_i, JSON.parse(response.body) ]
    rescue SystemCallError, IOError, SocketError, Timeout::Error, OpenSSL::SSL::SSLError, JSON::ParserError
      [ 0, {} ]
    end
  end
end
