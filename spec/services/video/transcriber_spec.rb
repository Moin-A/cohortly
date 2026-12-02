# frozen_string_literal: true

require "rails_helper"
require "base64"

RSpec.describe Video::Transcriber do
  let(:piece_bytes) { described_class::SAMPLE_RATE * described_class::BYTES_PER_SAMPLE * described_class::PIECE_SECONDS }
  let(:calls) { [] }
  let(:lock) { Mutex.new }
  let(:sleeps) { [] }

  # Google-shaped answer for one piece
  def ok(*triples)
    words = triples.map { |text, start, stop| { "word" => text, "startTime" => "#{start}s", "endTime" => "#{stop}s" } }
    [ 200, { "results" => [ { "alternatives" => [ { "words" => words } ] } ] } ]
  end

  # Each piece of the test file is filled with its own byte (index + 1), so the fake can tell which piece it got.
  def pcm_file(dir, pieces:, extra: 0)
    path = File.join(dir, "audio.pcm")
    File.binwrite(path, (0...pieces).map { |i| (i + 1).chr * piece_bytes }.join + ("\x01" * extra))
    path
  end

  def piece_index(body) = Base64.decode64(body[:audio][:content])[0].ord - 1

  def transcriber(&client)
    described_class.new(api_key: "k", language: "en-US", model: "video", sleeper: ->(seconds) { sleeps << seconds },
                        client: lambda { |body|
                          lock.synchronize { calls << body }
                          client.call(body)
                        })
  end

  it "sends every piece as raw 16 kHz audio and puts each word on the whole file's timeline" do
    Dir.mktmpdir do |dir|
      path = pcm_file(dir, pieces: 3)
      result = transcriber { |body| ok([ "piece#{piece_index(body)}", 1.5, 2.0 ]) }.transcribe_file(path)

      expect(result.map(&:text)).to eq(%w[piece0 piece1 piece2])
      expect(result.map(&:start)).to eq([ 1.5, 1.5 + described_class::PIECE_SECONDS, 1.5 + described_class::PIECE_SECONDS * 2 ])
      expect(result.map(&:stop)).to eq([ 2.0, 2.0 + described_class::PIECE_SECONDS, 2.0 + described_class::PIECE_SECONDS * 2 ])
      expect(calls.size).to eq(3)
      expect(calls.first[:config]).to include(encoding: "LINEAR16", sampleRateHertz: described_class::SAMPLE_RATE,
                                              languageCode: "en-US", model: "video", enableWordTimeOffsets: true)
    end
  end

  it "sends a shorter final piece for the rest of the file" do
    Dir.mktmpdir do |dir|
      path = pcm_file(dir, pieces: 1, extra: 1000)
      sizes = []
      transcriber { |body| sizes << Base64.decode64(body[:audio][:content]).bytesize; [ 200, {} ] }.transcribe_file(path)

      expect(sizes.sort).to eq([ 1000, piece_bytes ])
    end
  end

  it "returns no words for silence" do
    Dir.mktmpdir do |dir|
      expect(transcriber { [ 200, {} ] }.transcribe_file(pcm_file(dir, pieces: 2))).to eq([])
    end
  end

  it "tries a rate-limited piece again, after waiting" do
    Dir.mktmpdir do |dir|
      attempts = Hash.new(0)
      result = transcriber do |body|
        index = piece_index(body)
        attempts[index] += 1
        index == 1 && attempts[index] == 1 ? [ 429, { "error" => { "message" => "slow down" } } ] : ok([ "w#{index}", 0.0, 0.5 ])
      end.transcribe_file(pcm_file(dir, pieces: 2))

      expect(result.map(&:text)).to eq(%w[w0 w1])
      expect(attempts[1]).to eq(2)
      expect(sleeps.size).to eq(1)
    end
  end

  it "leaves out a piece that keeps failing and keeps the others" do
    Dir.mktmpdir do |dir|
      attempts = Hash.new(0)
      result = transcriber do |body|
        index = piece_index(body)
        attempts[index] += 1
        index == 1 ? [ 503, {} ] : ok([ "w#{index}", 0.0, 0.5 ])
      end.transcribe_file(pcm_file(dir, pieces: 3))

      expect(result.map(&:text)).to eq(%w[w0 w2])
      expect(attempts[1]).to eq(described_class::ATTEMPTS)
    end
  end

  it "treats a network failure (status 0) like a busy server" do
    Dir.mktmpdir do |dir|
      first = true
      result = transcriber { first ? (first = false; [ 0, {} ]) : ok([ "w", 0.0, 0.5 ]) }.transcribe_file(pcm_file(dir, pieces: 1))

      expect(result.map(&:text)).to eq([ "w" ])
    end
  end

  it "stops at once, without retrying, when Google rejects the key or request" do
    Dir.mktmpdir do |dir|
      client = transcriber { [ 403, { "error" => { "message" => "API key not valid" } } ] }

      expect { client.transcribe_file(pcm_file(dir, pieces: 3)) }
        .to raise_error(Video::TranscriptionError, /403.*API key not valid/)
      expect(calls.size).to be <= 3
      expect(sleeps).to be_empty
    end
  end

  it "never puts the API key in an error message" do
    Dir.mktmpdir do |dir|
      client = described_class.new(api_key: "super-secret-key", language: "en-US", model: "video",
                                   client: ->(_body) { [ 400, { "error" => { "message" => "bad request" } } ] })

      expect { client.transcribe_file(pcm_file(dir, pieces: 1)) }
        .to raise_error(Video::TranscriptionError) { |error| expect(error.message).not_to include("super-secret-key") }
    end
  end
end
