# frozen_string_literal: true

# Saves a recording whose browser went away (a reload, a crash) with the parts
# that arrived before it did.
class FinishRecordingJob < ApplicationJob
  RETRY_ATTEMPTS = 5

  queue_as :maintenance

  # After the last attempt it's still "recording", so the sweeper tries again.
  retry_on Video::StorageUnavailable, attempts: RETRY_ATTEMPTS, wait: :polynomially_longer do |_job, error|
    Rails.logger.warn("Recording not saved yet: #{error.message}")
  end
  discard_on ActiveJob::DeserializationError

  def perform(media_file) = media_file.finish_recording!
end
