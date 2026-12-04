class MediaFile < ApplicationRecord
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

  # Active Storage attachment for the form's `file_field :file`. Stored in the
  # active_storage_* tables, so no column on media_files is needed.
  # :small is Mastodon's thumbnail style, resolved via file.variant(:small).
  has_one_attached :file do |attachable|
    attachable.variant :small, resize_to_limit: [ 640, 360 ]
  end

  # A frame from the video, shown while processing and before playback.
  has_one_attached :poster

  # What browser recorders (MediaRecorder) produce: WebM in Chrome and
  # Firefox, MP4 in Safari. Maps to the original's file extension.
  RECORDING_EXTENSIONS = { "video/webm" => "webm", "video/mp4" => "mp4" }.freeze
  # S3 numbers parts 1..10,000.
  MAX_RECORDING_PARTS = 10_000

  # Videos move processing → ready (or failed) as their transcode runs.
  # Images and audio are always ready. Browser recordings start as recording
  # (parts arriving in S3), then uploading while the parts are joined.
  enum :status, { recording: "recording", uploading: "uploading", processing: "processing", ready: "ready",
                  failed: "failed" }, default: "ready"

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
    return VIDEO_MIME_TYPES.include?(file.blob.content_type) if file.attached?

    RECORDING_EXTENSIONS.key?(content_type)
  end

  # Opens an S3 multipart upload for a browser recording. content_type may
  # carry codecs ("video/webm;codecs=vp9,opus"); only the type is kept.
  def self.start_recording!(user:, content_type:)
    type = content_type.to_s.split(";").first.to_s.strip.downcase
    raise ArgumentError, "unsupported recording type #{content_type.inspect}" unless RECORDING_EXTENSIONS.key?(type)

    transaction do
      media_file = create!(user:, status: "recording", content_type: type)
      key = "uploads/#{media_file.id}/#{SecureRandom.uuid}/recording.#{RECORDING_EXTENSIONS.fetch(type)}"
      upload_id = Video::Storage.default.start_multipart_upload(key, content_type: type)
      media_file.update!(source_key: key, upload_id:)
      media_file
    end
  end

  # A presigned URL the browser PUTs one part to. Touching updated_at marks
  # the recording as alive for SweepAbandonedRecordingsJob.
  def recording_part_url(part_number)
    raise ArgumentError, "part number out of range" unless (1..MAX_RECORDING_PARTS).cover?(part_number)

    touch
    Video::Storage.default.part_upload_url(source_key, upload_id:, part_number:)
  end

  # Joins the parts into one object and hands it to the transcoder. A
  # recording that never got a part is discarded instead.
  def finish_recording!
    update!(status: "uploading")
    Video::Storage.default.complete_multipart_upload(source_key, upload_id:)
    update!(upload_id: nil)
    start_transcode!(source_key)
  rescue Video::Storage::NoParts
    discard_recording!
    raise
  end

  def discard_recording!
    Video::Storage.default.abort_multipart_upload(source_key, upload_id:) if upload_id.present?
    destroy!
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
  end

  def transcode_failed!(transcode, reason)
    return unless current_transcode_id == transcode.id

    update!(status: "failed", failure_reason: reason)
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
