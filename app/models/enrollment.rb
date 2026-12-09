# frozen_string_literal: true

# A Student in a Cohort. Only an active enrollment gives access (Cohort#member?);
# refunded and cancelled ones stay as history.
class Enrollment < ApplicationRecord
  STATUSES = %w[active refunded cancelled].freeze

  belongs_to :student
  belongs_to :cohort

  enum :status, STATUSES.index_by(&:itself), default: "active"
  attribute :enrolled_at, default: -> { Time.current }
end
