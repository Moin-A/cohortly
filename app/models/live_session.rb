# frozen_string_literal: true

# One live class for a cohort. Holds the class's own state only: who is
# connected to Cloudflare, the teacher included, lives in its participants.
# Planned as an activity in a chapter it's "scheduled"; "Go live" on that
# activity starts it ("starting").
class LiveSession < ApplicationRecord
  include Activitable

  STATUSES = %w[scheduled starting live ended].freeze
  ACTIVE = %w[starting live].freeze

  belongs_to :cohort
  has_many :participants, class_name: "LiveSessionParticipant", inverse_of: :live_session, dependent: :delete_all
  has_one :teacher, class_name: "LiveSessionParticipant::Teacher", inverse_of: :live_session
  has_many :students, class_name: "LiveSessionParticipant::Student", inverse_of: :live_session
  # In order. Usually one; more if the teacher's page was reloaded.
  has_many :recordings, -> { order(:id) }, class_name: "MediaFile", inverse_of: :live_session, dependent: :nullify

  enum :status, STATUSES.index_by(&:itself), default: "starting"

  scope :active, -> { where(status: ACTIVE) }

  validate :scheduled_end_after_start

  # Who may take part is decided by the cohort: its teacher teaches every
  # class, and its members (teacher or actively enrolled students) may join.
  delegate :taught_by?, :member?, to: :cohort

  # Whether a member may connect now: the teacher once it's starting and
  # until it ends, students only while it's live. A scheduled class is
  # closed until it's started.
  def open_to?(user) = taught_by?(user) ? on? : live?

  # Started and not ended yet.
  def on? = status.in?(ACTIVE)

  # The kind of participant row this user gets: the cohort's teacher
  # publishes, everyone else watches.
  def participant_class_for(user)
    taught_by?(user) ? LiveSessionParticipant::Teacher : LiveSessionParticipant::Student
  end

  # Go live. A class that was started but never got on air goes back to being
  # planned, to make room. False if this one was started before.
  def start
    cohort.with_lock do
      next false unless reload.scheduled?

      cohort.live_sessions.starting.update_all(status: "scheduled", updated_at: Time.current)
      update!(status: "starting")
    end
  end

  # One of its recordings can be watched. If it never went live, the teacher
  # uploaded a video instead, and that was the class.
  def recording_ready
    update!(status: "ended", ended_at: Time.current) if scheduled?
    broadcast_recording("recording_ready")
  end

  # Still planned if it was: another video can be uploaded.
  def recording_failed = broadcast_recording("recording_failed")

  private

  # The cohort's page reloads, wherever it's open.
  def broadcast_recording(type) = CohortChannel.broadcast_to(cohort, { type:, live_session_id: id })

  def scheduled_end_after_start
    return if scheduled_start_at.blank? || scheduled_end_at.blank? || scheduled_end_at > scheduled_start_at

    errors.add(:scheduled_end_at, :after_start)
  end
end
