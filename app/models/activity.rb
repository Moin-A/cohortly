# frozen_string_literal: true

# One item in a chapter. What's shared (title, place in the chapter) is here;
# what each kind needs is in its own table: activity.live_session, .lesson,
# .assignment or .quiz (delegated_type). Destroying the activity destroys
# that record too.
class Activity < ApplicationRecord
  TYPES = %w[LiveSession Lesson Assignment Quiz].freeze

  include Positioned
  positioned_within :chapter_id
  include PlanLimited
  limited_by :max_activities_per_chapter, teacher: -> { chapter&.cohort&.teacher }, count: -> { chapter.activities }

  belongs_to :chapter
  delegated_type :activitable, types: TYPES, dependent: :destroy

  delegate :cohort, to: :chapter

  validates :title, presence: true, length: { maximum: Globals::ACTIVITY_TITLE_MAX_LENGTH }
  validate :live_session_in_same_cohort

  private

  # A live session also belongs to its cohort directly (for "one live class
  # at a time"), so it must be that chapter's cohort.
  def live_session_in_same_cohort
    return unless live_session? && chapter && activitable.cohort_id != chapter.cohort_id

    errors.add(:activitable, :other_cohort)
  end
end
