# frozen_string_literal: true

# A question about one class recording (Api::TranscriptSearchesController).
# Only the cohort's teacher and its enrolled students may ask; the embeddings
# service finds the matching moments in the transcript.
class TranscriptSearch
  include ActiveModel::Model

  attr_accessor :user, :media_file, :query

  validates :query, presence: true, length: { maximum: Globals::TRANSCRIPT_SEARCH_QUERY_MAX_LENGTH }

  # Whether the user may search this recording: it belongs to a class of a
  # cohort they teach or are actively enrolled in.
  def visible?
    media_file&.live_session&.member?(user) || false
  end

  # The answer and the moments it came from, with only what the app shows.
  # Raises Embeddings::Error when the service gives no usable answer.
  def results
    result = Embeddings::Client.default.search(media_file.id, query, user:)
    {
      answer: result["answer"],
      sources: Array(result["sources"]).map { it.slice("text", "start", "end") }
    }
  end
end
