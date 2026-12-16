# frozen_string_literal: true

# One plan in the price list (Free, Monthly, Yearly). A null limit means no
# cap. A teacher never reads limits from here: subscribe! copies them onto
# the subscription, so changing a plan only affects new subscriptions.
class Plan < ApplicationRecord
  has_many :subscriptions, dependent: :restrict_with_error

  enum :interval, Globals::PLAN_INTERVALS.index_by(&:itself), prefix: :billed

  validates :key, :name, presence: true
  validates :key, uniqueness: true
  validates :price_paise, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates(*Globals::PLAN_LIMITS, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true)

  def self.free = find_by!(key: "free")

  # Adds the launch plans to databases built from schema.rb (tests, db:setup),
  # which skip migration data. Never overwrites a plan that already exists.
  def self.seed!
    Globals::PLAN_DEFAULTS.each { |attributes| find_or_create_by!(key: attributes[:key]) { |plan| plan.assign_attributes(attributes) } }
  end

  # A new active subscription for the teacher, with this plan's limits and
  # price copied in. Any live subscription is cancelled first, in the same
  # transaction, so a teacher never has two (or none) live at once.
  def subscribe!(teacher)
    transaction do
      teacher.subscriptions.live.update_all(status: "cancelled", updated_at: Time.current)
      teacher.subscriptions.create!(plan: self, price_paise: price_paise, currency: currency, **slice(*Globals::PLAN_LIMITS).symbolize_keys)
    end
  end
end
