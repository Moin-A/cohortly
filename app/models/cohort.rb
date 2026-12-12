# frozen_string_literal: true

class Cohort < ApplicationRecord
  belongs_to :teacher
  has_many :enrollments, dependent: :restrict_with_error
  has_many :students, through: :enrollments
  has_many :live_sessions, dependent: :destroy
  has_many :chapters, -> { order(:position) }, inverse_of: :cohort, dependent: :destroy
  has_many :activities, through: :chapters

  def taught_by?(user) = user.present? && teacher_id == user.id

  # Has an active enrollment (refunded and cancelled ones don't count).
  def enrolled?(user) = user.present? && enrollments.active.exists?(student_id: user.id)

  # May see the cohort's live classes: its teacher or an enrolled student.
  def member?(user) = taught_by?(user) || enrolled?(user)
end
