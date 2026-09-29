# frozen_string_literal: true

# Chunked video transcoding (Phase 5). Shared HLS constants and the error
# classes jobs rescue by category:
#   InvalidInput       – not a usable video; retrying can't help
#   TranscodeError     – ffmpeg failed or timed out; worth retrying
#   StorageUnavailable – the bucket couldn't be reached; worth retrying
#   VerificationError  – the joined output doesn't match the source; fail loudly
module Video
  SEGMENT_SECONDS = 6
  SEGMENT_PATTERN = "seg_%05d.ts"

  def self.segment_name(index) = format(SEGMENT_PATTERN, index)

  class Error < StandardError; end
  class InvalidInput < Error; end
  class TranscodeError < Error; end
  class StorageUnavailable < Error; end
  class VerificationError < Error; end
  class TranscriptionError < Error; end # Google refused the request (bad key, bad language…)
  class NotificationError < Error; end # RabbitMQ didn't durably accept the publish
end
