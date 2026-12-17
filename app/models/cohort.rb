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
  # The class that's on, if any: an index allows one at a time.
  has_one :current_live_session, -> { active }, class_name: "LiveSession", inverse_of: :cohort
  has_many :chapters, -> { order(:position) }, inverse_of: :cohort, dependent: :destroy
  has_many :activities, through: :chapters
  has_one :join_link, dependent: :destroy
  has_one_attached :image

  enum :status, Globals::COHORT_STATUSES.index_by(&:itself), default: "draft"

  validates :title, presence: true, length: { maximum: Globals::COHORT_TITLE_MAX_LENGTH }
  validates :description, length: { maximum: Globals::COHORT_DESCRIPTION_MAX_LENGTH }
  validates :price_paise, numericality: { only_integer: true, greater_than_or_equal_to: 0 }
  validates :price_paise, comparison: { less_than_or_equal_to: Globals::COHORT_PRICE_MAX_PAISE, message: :price_max }, allow_nil: true
  validates :capacity, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
  validates :capacity, presence: { message: :needed_to_publish }, if: :published?
  validate :ends_after_start
  validate :acceptable_image
  validate :price_on_paid_plan, if: :will_save_change_to_price_paise?
  validate :seats_for_enrolled_students, if: :will_save_change_to_capacity?
  validate :seats_within_plan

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

  # Publishes it and creates its join link, once: submitting again changes
  # nothing. False, with errors, when it isn't ready. The lock keeps a double
  # click from creating two links.
  def submit
    with_lock do
      update(status: "published") && (join_link || create_join_link!).present?
    end
  end

  # By its end date alone: a cohort may have one without a start date.
  def finished? = ends_at.present? && ends_at.past?

  # Why new students can't join, or nil if they can.
  def closed_reason
    if !published? || teacher.plan_ended? then :not_open
    elsif finished? then :finished
    elsif seats_left.zero? then :full
    end
  end

  def seats_left = [ capacity.to_i - enrollments.active.count, 0 ].max

  # Gives the student a seat; false if it's closed (closed_reason). One who left
  # gets the same enrollment back. The lock makes two students after the last
  # seat take turns.
  def enroll(student)
    with_lock do
      next true if enrolled?(student)
      next false if closed_reason

      enrollments.find_or_initialize_by(student:).update!(status: "active", enrolled_at: Time.current, ended_at: nil)
    end
  end

  # The most seats this cohort can have: the plan's, less what the teacher's
  # other cohorts have taken. Finished cohorts give theirs back. nil means
  # no cap.
  def max_capacity
    seats = teacher.current_subscription&.seat_count
    return if seats.nil?

    taken = teacher.cohorts.unset_or_from(:ends_at).where.not(id:).sum(:capacity)
    [ seats - taken, 0 ].max
  end

  # Whether the teacher's plan lets them charge for it.
  def can_charge? = teacher.current_subscription&.paid_cohorts || false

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

  def price_on_paid_plan
    errors.add(:price_paise, :paid_plan_only) if price_paise.to_i.positive? && teacher && !can_charge?
  end

  def seats_for_enrolled_students
    enrolled = enrollments.active.count
    errors.add(:capacity, :below_enrolled, count: enrolled) if capacity.to_i < enrolled
  end

  # Checked when seats are added, or a finished cohort is reopened. Not on
  # other edits, so a teacher over their limit after changing plan can still
  # make them.
  def seats_within_plan
    return if teacher.nil? || capacity.nil? || finished?
    return unless capacity > capacity_was.to_i || ends_at_was&.past?

    maximum = max_capacity
    errors.add(:capacity, :over_plan, count: maximum, seats: teacher.current_subscription.seat_count) if maximum && capacity > maximum
  end

  # A JPEG, PNG or WebP up to COHORT_IMAGE_MAX_BYTES. The type comes from the
  # file's contents (Active Storage identifies it), not its name.
  def acceptable_image
    return unless image.attached?

    errors.add(:image, :image_type) unless Globals::COHORT_IMAGE_TYPES.include?(image.blob.content_type)
    errors.add(:image, :image_size) if image.blob.byte_size > Globals::COHORT_IMAGE_MAX_BYTES
  end
end
