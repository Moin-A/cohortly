class Cohort < ApplicationRecord
  belongs_to :teacher
  has_many :enrollments, dependent: :restrict_with_error
  has_many :students, through: :enrollments
  has_many :live_sessions, dependent: :destroy

  # Who may watch this cohort's live sessions: its teacher, and students
  # with an active enrollment.
  def member?(user)
    user.id == teacher_id || enrollments.exists?(student_id: user.id, status: "active")
  end
end
