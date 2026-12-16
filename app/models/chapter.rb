# frozen_string_literal: true

# A part of a cohort ("Week 1: Research"), holding its activities in order.
class Chapter < ApplicationRecord
  include Positioned
  positioned_within :cohort_id
  include PlanLimited
  limited_by :max_chapters_per_cohort, teacher: -> { cohort&.teacher }, count: -> { cohort.chapters }

  belongs_to :cohort
  has_many :activities, -> { order(:position) }, inverse_of: :chapter, dependent: :destroy

  validates :title, presence: true, length: { maximum: Globals::CHAPTER_TITLE_MAX_LENGTH }
end
