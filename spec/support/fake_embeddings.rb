# frozen_string_literal: true

# Specs tagged :fake_embeddings get this in place of the real embeddings
# service (Embeddings::Client): no HTTP, and the spec decides what search
# returns. Set `error` to act as if the service were down.
class FakeEmbeddings
  attr_reader :searches
  attr_accessor :result, :error

  def initialize
    @searches = []
    @result = {
      "answer" => "The budget is due on Friday.",
      "sources" => [ { "text" => "the budget is due Friday", "start" => 754.2, "end" => 758.9, "score" => 0.83, "sequence_index" => 42 } ]
    }
  end

  def search(media_file_id, query, user:, activity_ids: [])
    searches << { media_file_id:, query:, user:, activity_ids: }
    raise error if error

    result
  end
end

module FakeEmbeddingsHelper
  def embeddings
    @embeddings ||= FakeEmbeddings.new
  end
end

RSpec.configure do |config|
  config.include FakeEmbeddingsHelper, :fake_embeddings
  config.before(:each, :fake_embeddings) { allow(Embeddings::Client).to receive(:default).and_return(embeddings) }
end
