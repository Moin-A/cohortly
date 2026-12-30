# frozen_string_literal: true

# A question about one class recording (Api::TranscriptSearchesController).
# Only the cohort's teacher and its enrolled students may ask; the embeddings
# service finds the matching moments in the transcript, and the matching parts
# of the assignments in the same chapter.
class TranscriptSearch
  include ActiveModel::Model

  attr_accessor :user, :media_file, :query

  validates :query, presence: true, length: { maximum: Globals::TRANSCRIPT_SEARCH_QUERY_MAX_LENGTH }

  # Whether the user may search this recording: it belongs to a class of a
  # cohort they teach or are actively enrolled in.
  def visible?
    media_file&.live_session&.member?(user) || false
  end

  # The answer and what it came from, with only what the app shows. A part of
  # an assignment has text, but no start or end.
  # Raises Embeddings::Error when the service gives no usable answer.
  def results
    result = Embeddings::Client.default.search(media_file.id, query, user:, activity_ids:)
    {
      answer: result["answer"],
      sources: Array(result["sources"]).map { it.slice("text", "start", "end") }
    }
  end

  private

  # The assignments in the chapter this class was planned in; none for a class
  # that wasn't planned. Unpublished ones never reach the embeddings service.
  def activity_ids
    chapter = media_file.live_session.activity&.chapter
    chapter ? chapter.activities.assignments.ids : []
  end
end
