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
  # :small is Mastodon's thumbnail style, resolved via file.variant(:small).
  has_one_attached :file do |attachable|
    attachable.variant :small, resize_to_limit: [640, 360]
  end

  validate :acceptable_content_type
  validate :acceptable_size

  # Focal point is a normalized coordinate: -1.0..1.0, 0.0 = center.
  validates :focus_x, :focus_y, numericality: { in: -1.0..1.0 }

  # Process image uploads before they are stored: runs after validation (so
  # Phase 1's raw type/size checks still see the original) but before the blob
  # is uploaded, so the un-normalized file never lands in storage. The pipeline
  # normalizes the bytes and computes the blurhash from them.
  before_save :process_image

  private

  def process_image
    change = attachment_changes["file"]
    return unless change.is_a?(ActiveStorage::Attached::Changes::CreateOne)
    return unless IMAGE_MIME_TYPES.include?(change.blob.content_type)

    raw = read_pending_upload(change.attachable)
    return if raw.nil?

    context = MediaProcessing::Context.new(bytes: raw)
    MediaProcessing.image_pipeline.handle(context)

    self.blurhash = context.blurhash
    self.width = context.width
    self.height = context.height
    self.background_color = context.background_color
    # Re-attaching replaces the pending change with the normalized JPEG, which
    # is what actually gets uploaded on save. It is a Blob-less hash, not a
    # stored blob, so this does not re-trigger processing on later saves.
    file.attach(io: StringIO.new(context.bytes), filename: normalized_filename(change), content_type: "image/jpeg")
  end

  # Reads the bytes of a not-yet-stored upload across the attachable shapes we
  # accept: a hash with :io, or an object that responds to read (UploadedFile).
  def read_pending_upload(attachable)
    io =
      if attachable.is_a?(Hash) then attachable[:io]
      elsif attachable.respond_to?(:read) then attachable
      end
    return if io.nil?

    io.rewind if io.respond_to?(:rewind)
    io.read
  end

  def normalized_filename(change)
    base = File.basename(change.blob.filename.to_s, ".*")
    "#{base}.jpg"
  end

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
