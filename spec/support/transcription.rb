# frozen_string_literal: true

# Turns captions on for a spec and puts a fake in place of Google, so no
# example can reach the real API (or the key in .env). Examples set what the
# fake returns: allow(transcriber).to receive(:transcribe_file).and_return(words).
RSpec.shared_context "with transcription" do
  let(:transcriber) { instance_double(Video::Transcriber) }

  around do |example|
    settings = Rails.configuration.x.transcription
    saved = settings.dup
    settings.merge!(enabled: true, language: "en-US", model: "video", api_key: "test-key")
    example.run
  ensure
    settings.replace(saved)
  end

  before { allow(Video::Transcriber).to receive(:default).and_return(transcriber) }

  def words(*triples)
    triples.map { |text, start, stop| Video::Transcriber::Word.new(text:, start:, stop:) }
  end
end
