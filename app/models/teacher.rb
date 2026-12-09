class Teacher < User
  has_many :cohorts, foreign_key: :teacher_id, inverse_of: :teacher, dependent: :restrict_with_error
end
