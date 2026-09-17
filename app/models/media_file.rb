class MediaFile < ApplicationRecord
  # Mastodon's media allow-lists, ported to Active Storage.
  IMAGE_MIME_TYPES = %w[image/jpeg image/png image/gif image/webp image/heic image/heif image/avif].freeze
  VIDEO_MIME_TYPES = %w[video/webm video/mp4 video/quicktime video/x-m4v].freeze
  AUDIO_MIME_TYPES = %w[audio/mpeg audio/ogg audio/wav audio/flac audio/opus audio/aac audio/mp4].freeze
  ALLOWED_MIME_TYPES = (IMAGE_MIME_TYPES + VIDEO_MIME_TYPES + AUDIO_MIME_TYPES).freeze

  # Size caps: 40 MB for images (raised from Mastodon's 16 MB for our
  # video/image use case), 99 MB for video/audio.
  IMAGE_SIZE_LIMIT = 40.megabytes
  AUDIOVISUAL_SIZE_LIMIT = 99.megabytes

  # optional: true matches the nullable user_id column, so records without a
  # user (e.g. existing rows and specs) stay valid.
  belongs_to :user, optional: true

  # Active Storage attachment for the form's `file_field :file`. Stored in the
  # active_storage_* tables, so no column on media_files is needed.
  has_one_attached :file

  validate :acceptable_content_type
  validate :acceptable_size

  private

  def acceptable_content_type
    return unless file.attached?
    return if ALLOWED_MIME_TYPES.include?(file.blob.content_type)

    errors.add(:file, "is not an accepted file type")
  end

  def acceptable_size
    return unless file.attached?
    return if file.blob.byte_size <= size_limit

    errors.add(:file, "is too large")
  end

  # Images get the smaller cap; everything else (video/audio) the larger one.
  def size_limit
    IMAGE_MIME_TYPES.include?(file.blob.content_type) ? IMAGE_SIZE_LIMIT : AUDIOVISUAL_SIZE_LIMIT
  end
end
