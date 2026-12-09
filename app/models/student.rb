class Student < User
  has_many :enrollments, foreign_key: :student_id, inverse_of: :student, dependent: :restrict_with_error
  has_many :cohorts, through: :enrollments
end
