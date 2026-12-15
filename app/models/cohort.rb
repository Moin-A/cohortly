# frozen_string_literal: true

# One run of a course: a teacher, a title and description, dates, students
# (through enrollments), and its content in chapters of activities. There's
# no separate Course; running the same content again will be "duplicate
# cohort".
class Cohort < ApplicationRecord
  include PlanLimited
  # Counts every cohort the teacher has: cohorts have no draft/published
  # status yet, so all of them count.
  limited_by :max_cohorts, teacher: -> { teacher }, count: -> { teacher.cohorts }

  belongs_to :teacher
  has_many :enrollments, dependent: :restrict_with_error
  has_many :students, through: :enrollments
  has_many :live_sessions, dependent: :destroy
  has_many :chapters, -> { order(:position) }, inverse_of: :cohort, dependent: :destroy
  has_many :activities, through: :chapters
  has_one_attached :image

  validates :title, presence: true, length: { maximum: Globals::COHORT_TITLE_MAX_LENGTH }
  validates :description, length: { maximum: Globals::COHORT_DESCRIPTION_MAX_LENGTH }
  validate :ends_after_start
  validate :acceptable_image

  # Rows where the date column is unset, or at or after now.
  scope :unset_or_from, ->(column, now = Time.current) { where(column => nil).or(where(column => now..)) }

  # Upcoming / ongoing / past come from the dates, so there's nothing to keep
  # in step. A cohort without a start date counts as upcoming.
  scope :upcoming, ->(now = Time.current) { unset_or_from(:starts_at, now) }
  scope :ongoing, ->(now = Time.current) { where(starts_at: ..now).merge(unset_or_from(:ends_at, now)) }
  scope :past, ->(now = Time.current) { where(ends_at: ...now) }

  def schedule_status(now = Time.current)
    if starts_at.nil? || starts_at > now then "upcoming"
    elsif ends_at && ends_at < now then "past"
    else "ongoing"
    end
  end

  # The cohorts a user can see: the ones a teacher teaches, or the ones a
  # student is actively enrolled in.
  def self.visible_to(user)
    case user
    when Teacher then where(teacher: user)
    when Student then where(id: user.enrollments.active.select(:cohort_id))
    else none
    end
  end

  def taught_by?(user) = user.present? && teacher_id == user.id

  # Has an active enrollment (refunded and cancelled ones don't count).
  def enrolled?(user) = user.present? && enrollments.active.exists?(student_id: user.id)

  # May see the cohort's live classes: its teacher or an enrolled student.
  def member?(user) = taught_by?(user) || enrolled?(user)

  private

  def ends_after_start
    return if starts_at.blank? || ends_at.blank? || ends_at > starts_at

    errors.add(:ends_at, :after_start)
  end

  # A JPEG, PNG or WebP up to COHORT_IMAGE_MAX_BYTES. The type comes from the
  # file's contents (Active Storage identifies it), not its name.
  def acceptable_image
    return unless image.attached?

    errors.add(:image, :image_type) unless Globals::COHORT_IMAGE_TYPES.include?(image.blob.content_type)
    errors.add(:image, :image_size) if image.blob.byte_size > Globals::COHORT_IMAGE_MAX_BYTES
  end
end
