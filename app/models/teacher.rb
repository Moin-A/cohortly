class Teacher < User
  has_many :cohorts, foreign_key: :teacher_id, inverse_of: :teacher, dependent: :restrict_with_error
  has_many :subscriptions, foreign_key: :teacher_id, inverse_of: :teacher, dependent: :restrict_with_error

  # Every teacher starts on Free.
  after_create { subscribe_to!(Plan.free) }

  # The live ones (active or past_due), as a list: at most one. The rest are
  # history.
  def live_subscription = subscriptions.live

  # The one that counts now, or nil.
  def current_subscription = live_subscription.first

  # Moves them onto the plan, on its terms as they are now. The live
  # subscription is cancelled in the same transaction, so a teacher never has
  # two (or none) live at once.
  def subscribe_to!(plan)
    transaction do
      current_subscription&.cancel!
      live_subscription.create!(plan:, **plan.terms.symbolize_keys)
    end
  end

  # Cancelled or expired, with nothing live since: their cohorts are locked.
  # Students keep access, but the teacher can't change anything or start a
  # class until they renew.
  def plan_ended? = current_subscription.nil?
end
