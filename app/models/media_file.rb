class MediaFile < ApplicationRecord
  include BrowserRecording

  # Mastodon's media allow-lists, ported to Active Storage.
  IMAGE_MIME_TYPES = %w[image/jpeg image/png image/gif image/webp image/heic image/heif image/avif].freeze
  VIDEO_MIME_TYPES = %w[video/webm video/mp4 video/quicktime video/x-m4v].freeze
  AUDIO_MIME_TYPES = %w[audio/mpeg audio/ogg audio/wav audio/flac audio/opus audio/aac audio/mp4].freeze
  ALLOWED_MIME_TYPES = (IMAGE_MIME_TYPES + VIDEO_MIME_TYPES + AUDIO_MIME_TYPES).freeze

  # Size caps: 40 MB for images (raised from Mastodon's 16 MB), 20 GB for video
  # (long-form recordings, transcoded in slices, Phase 5), 99 MB for audio.
  IMAGE_SIZE_LIMIT = 40.megabytes
  VIDEO_SIZE_LIMIT = 20.gigabytes
  AUDIO_SIZE_LIMIT = 99.megabytes

  # optional: true matches the nullable user_id column, so records without a
  # user (e.g. existing rows and specs) stay valid.
  belongs_to :user, optional: true
  # The class it's a recording of.
  belongs_to :live_session, optional: true

  # Active Storage attachment for the form's `file_field :file`. Stored in the
  # active_storage_* tables, so no column on media_files is needed.
  # :small is Mastodon's thumbnail style, resolved via file.variant(:small).
  has_one_attached :file do |attachable|
    attachable.variant :small, resize_to_limit: [ 640, 360 ]
  end

  # A frame from the video, shown while processing and before playback.
  has_one_attached :poster

  # Videos move processing → ready (or failed) as their transcode runs.
  # Images and audio are always ready. BrowserRecording has two states before them.
  enum :status, %w[recording uploading processing ready failed].index_by(&:itself), default: "ready"

  has_many :transcodes, dependent: :destroy
  belongs_to :current_transcode, class_name: "Transcode", optional: true

  validate :acceptable_content_type
  validate :acceptable_size

  # Focal point is a normalized coordinate: -1.0..1.0, 0.0 = center.
  validates :focus_x, :focus_y, numericality: { in: -1.0..1.0 }

  # Process image uploads before they are stored: runs after validation (so
  # Phase 1's raw type/size checks still see the original) but before the blob
  # is uploaded, so the un-normalized file never lands in storage. The pipeline
  # normalizes the bytes and computes the blurhash from them.
  before_save :process_image

  # Video uploads are transcoded in the background. The decision is taken
  # before save (while the pending upload is visible) and the job enqueued
  # after commit, once Active Storage has stored the blob. Its own after_commit
  # is declared earlier (has_one_attached), so it runs first.
  before_save :prepare_video_upload
  after_commit :enqueue_video_start, on: %i[create update]

  def video?
    file.attached? && VIDEO_MIME_TYPES.include?(file.blob.content_type)
  end

  # Starts a fresh transcode of the original at source_key. Older attempts are
  # superseded: their jobs exit when they notice, and their output is removed
  # once the new one is ready.
  def start_transcode!(source_key)
    transcode = nil
    had_previous = transcodes.exists?(status: Transcode::ACTIVE + [ "ready" ])
    transaction do
      transcodes.where(status: Transcode::ACTIVE + [ "ready" ]).update_all(status: "superseded", updated_at: Time.current)
      transcode = transcodes.create!(source_key:, started_at: Time.current)
      update!(current_transcode: transcode, source_key:, status: "processing", hls_key: nil, failure_reason: nil)
    end
    PlanTranscodeJob.perform_later(transcode)
    publish_transcript_deleted if had_previous
    transcode
  end

  # The poster goes through the same image pipeline as uploads, so videos get
  # a blurhash, dimensions and background color too.
  def apply_poster!(jpeg_bytes)
    context = MediaProcessing::Context.new(bytes: jpeg_bytes)
    MediaProcessing.image_pipeline.handle(context)

    update!(
      poster: { io: StringIO.new(context.bytes), filename: "poster.jpg", content_type: "image/jpeg" },
      blurhash: context.blurhash, width: context.width, height: context.height,
      background_color: context.background_color
    )
  end

  def transcode_ready!(transcode)
    return unless current_transcode_id == transcode.id

    update!(status: "ready", hls_key: transcode.master_key, duration: transcode.duration, failure_reason: nil)
    live_session&.recording_ready
  end

  def transcode_failed!(transcode, reason)
    return unless current_transcode_id == transcode.id

    update!(status: "failed", failure_reason: reason)
    live_session&.recording_failed
  end

  private

  # No polling guard and no idempotency-tracking column needed here, unlike
  # NotifyTranscriptReadyJob: the moment of superseding is known synchronously,
  # and deleting an already-deleted media_file_id in Qdrant is a harmless no-op.
  def publish_transcript_deleted
    Video::TranscriptEvents.publish(Video::TranscriptEvents::DELETED_ROUTING_KEY, media_file_id: id)
  rescue Video::NotificationError => e
    Rails.logger.warn("Could not publish transcript.deleted for media_file #{id}: #{e.message}")
  end

  def prepare_video_upload
    change = attachment_changes["file"]
    return unless change.is_a?(ActiveStorage::Attached::Changes::CreateOne)

    if VIDEO_MIME_TYPES.include?(change.blob.content_type)
      assign_attributes(status: "processing", hls_key: nil, failure_reason: nil, duration: nil)
      @video_uploaded = true
    else
      assign_attributes(status: "ready", hls_key: nil)
    end
  end

  def enqueue_video_start
    return unless @video_uploaded

    @video_uploaded = false
    StartTranscodeJob.perform_later(self, file.blob.id)
  end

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

  def size_limit
    content_type = file.blob.content_type
    if IMAGE_MIME_TYPES.include?(content_type) then IMAGE_SIZE_LIMIT
    elsif VIDEO_MIME_TYPES.include?(content_type) then VIDEO_SIZE_LIMIT
    else AUDIO_SIZE_LIMIT
    end
  end
end
