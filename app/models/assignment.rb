# frozen_string_literal: true

# An activity learners hand work in for ("Due Fri, Dec 12"). Its document
# (instructions) is HTML from the rich text editor, blank to start with.
# Submissions come in phase 2.
class Assignment < ApplicationRecord
  include Activitable

  # Students' browsers show it, so scripts and the like never get stored.
  normalizes :instructions, with: ->(html) {
    Rails::HTML5::SafeListSanitizer.new.sanitize(html, tags: Globals::ASSIGNMENT_DOCUMENT_TAGS,
                                                       attributes: Globals::ASSIGNMENT_DOCUMENT_ATTRIBUTES).presence
  }

  validates :instructions, length: { maximum: Globals::ASSIGNMENT_DOCUMENT_MAX_LENGTH }
end
