class Teacher < User
  has_many :cohorts, foreign_key: :teacher_id, inverse_of: :teacher, dependent: :restrict_with_error
  has_many :subscriptions, foreign_key: :teacher_id, inverse_of: :teacher, dependent: :restrict_with_error
  # The live one (active or past_due); the rest are history.
  has_one :subscription, -> { live }, foreign_key: :teacher_id, inverse_of: :teacher

  # Every teacher starts on Free.
  after_create { Plan.free.subscribe!(self) }

  # Cancelled or expired, with nothing live since: their cohorts are locked.
  # Students keep access, but the teacher can't change anything or start a
  # class until they renew.
  def plan_ended? = subscription.nil?
end
