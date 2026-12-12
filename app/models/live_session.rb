# frozen_string_literal: true

# One live class for a cohort. Holds the class's own state only: who is
# connected to Cloudflare, the teacher included, lives in its participants.
class LiveSession < ApplicationRecord
  include Activitable

  STATUSES = %w[starting live ended].freeze
  ACTIVE = %w[starting live].freeze

  belongs_to :cohort
  has_many :participants, class_name: "LiveSessionParticipant", inverse_of: :live_session, dependent: :delete_all
  has_one :teacher, class_name: "LiveSessionParticipant::Teacher", inverse_of: :live_session
  has_many :students, class_name: "LiveSessionParticipant::Student", inverse_of: :live_session

  enum :status, STATUSES.index_by(&:itself), default: "starting"

  scope :active, -> { where(status: ACTIVE) }

  # Who may take part is decided by the cohort: its teacher teaches every
  # class, and its members (teacher or actively enrolled students) may join.
  delegate :taught_by?, :member?, to: :cohort

  # Whether a member may connect now: the teacher until the class ends,
  # students only once it's live.
  def open_to?(user) = taught_by?(user) ? !ended? : live?

  # The kind of participant row this user gets: the cohort's teacher
  # publishes, everyone else watches.
  def participant_class_for(user)
    taught_by?(user) ? LiveSessionParticipant::Teacher : LiveSessionParticipant::Student
  end
end
