# frozen_string_literal: true

# One live class for a cohort. Holds the class's own state only: who is
# connected to Cloudflare, the teacher included, lives in its participants.
class LiveSession < ApplicationRecord
  STATUSES = %w[starting live ended].freeze
  ACTIVE = %w[starting live].freeze

  belongs_to :cohort
  has_many :participants, class_name: "LiveSessionParticipant", inverse_of: :live_session, dependent: :delete_all
  has_one :teacher, class_name: "LiveSessionParticipant::Teacher", inverse_of: :live_session
  has_many :students, class_name: "LiveSessionParticipant::Student", inverse_of: :live_session

  enum :status, STATUSES.index_by(&:itself), default: "starting"

  scope :active, -> { where(status: ACTIVE) }
end
