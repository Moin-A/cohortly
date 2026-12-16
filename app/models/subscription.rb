# frozen_string_literal: true

# What one teacher bought: a plan, with its limits and price as they were at
# purchase. Limits are read from here, never from the plan; null means no
# cap. A teacher has at most one live (active or past_due) subscription.
class Subscription < ApplicationRecord
  STATUSES = %w[active past_due cancelled expired].freeze
  LIVE = %w[active past_due].freeze

  belongs_to :teacher
  belongs_to :plan

  enum :status, STATUSES.index_by(&:itself), default: "active"

  scope :live, -> { where(status: LIVE) }

  def cancel! = update!(status: "cancelled")
end
