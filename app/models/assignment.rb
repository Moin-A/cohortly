# frozen_string_literal: true

# An activity learners hand work in for ("Due Fri, Dec 12"). Its document is
# HTML from the rich text editor. The teacher's draft is in instructions;
# publishing moves it to published_instructions, which is all students see. So
# no draft means nothing has changed since. Submissions come in phase 2.
class Assignment < ApplicationRecord
  include Activitable

  # Students' browsers show it, so scripts and the like never get stored.
  normalizes :instructions, with: ->(html) {
    Rails::HTML5::SafeListSanitizer.new.sanitize(html, tags: Globals::ASSIGNMENT_DOCUMENT_TAGS,
                                                       attributes: Globals::ASSIGNMENT_DOCUMENT_ATTRIBUTES).presence
  }

  validates :instructions, length: { maximum: Globals::ASSIGNMENT_DOCUMENT_MAX_LENGTH }

  # Students' questions are answered from what's published too.
  after_update_commit -> { NotifyAssignmentPublishedJob.perform_later(self) }, if: :saved_change_to_published_instructions?

  # Shows the draft to students. Without one, what they see stays as it is. The
  # lock keeps an edit saved at the same moment from being lost.
  def publish
    with_lock do
      instructions.nil? || update(published_instructions: instructions, instructions: nil)
    end
  end

  def status
    return "draft" if published_instructions.nil?

    instructions ? "unpublished changes" : "published"
  end

  # What the teacher sees: the draft or, without one, what's published.
  def latest_instructions = instructions || published_instructions
end
