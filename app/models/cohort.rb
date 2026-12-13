# frozen_string_literal: true

class Cohort < ApplicationRecord
  belongs_to :teacher
  has_many :enrollments, dependent: :restrict_with_error
  has_many :students, through: :enrollments
  has_many :live_sessions, dependent: :destroy
  has_many :chapters, -> { order(:position) }, inverse_of: :cohort, dependent: :destroy
  has_many :activities, through: :chapters
  has_one_attached :image

  validate :acceptable_image

  def taught_by?(user) = user.present? && teacher_id == user.id

  # Has an active enrollment (refunded and cancelled ones don't count).
  def enrolled?(user) = user.present? && enrollments.active.exists?(student_id: user.id)

  # May see the cohort's live classes: its teacher or an enrolled student.
  def member?(user) = taught_by?(user) || enrolled?(user)

  private

  # A JPEG, PNG or WebP up to COHORT_IMAGE_MAX_BYTES. The type comes from the
  # file's contents (Active Storage identifies it), not its name.
  def acceptable_image
    return unless image.attached?

    errors.add(:image, :image_type) unless Globals::COHORT_IMAGE_TYPES.include?(image.blob.content_type)
    errors.add(:image, :image_size) if image.blob.byte_size > Globals::COHORT_IMAGE_MAX_BYTES
  end
end
