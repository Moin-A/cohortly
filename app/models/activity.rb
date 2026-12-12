# frozen_string_literal: true

# One item in a chapter. What's shared (title, place in the chapter) is here;
# what each kind needs is in its own table: activity.live_session, .lesson,
# .assignment or .quiz (delegated_type). Destroying the activity destroys
# that record too.
class Activity < ApplicationRecord
  TYPES = %w[LiveSession Lesson Assignment Quiz].freeze

  belongs_to :chapter
  delegated_type :activitable, types: TYPES, dependent: :destroy

  delegate :cohort, to: :chapter
end
