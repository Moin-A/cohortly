# frozen_string_literal: true

# Part-5a bridge: the form upload lands in Active Storage, but slices need the
# original in S3 (presigned range reads). Copies it there, then starts the
# transcode. Part 5b replaces this with direct multipart upload to S3.
class StartTranscodeJob < ApplicationJob
  RETRY_ATTEMPTS = 5

  queue_as :default

  retry_on Video::StorageUnavailable, attempts: RETRY_ATTEMPTS, wait: :polynomially_longer do |job, error|
    job.arguments.first.update!(status: "failed", failure_reason: error.message)
  end

  def perform(media_file, blob_id)
    blob = media_file.file.blob
    return unless blob&.id == blob_id # replaced since; the newer upload has its own job

    key = "uploads/#{media_file.id}/#{SecureRandom.uuid}/#{blob.filename.sanitized}"
    blob.open { |file| Video::Storage.default.upload_file(key, file.path, content_type: blob.content_type) }
    media_file.start_transcode!(key)
  end
end
