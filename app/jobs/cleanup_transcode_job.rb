# frozen_string_literal: true

# Deletes an old attempt's HLS output. Never touches the attempt that is
# currently being played.
class CleanupTranscodeJob < ApplicationJob
  queue_as :maintenance

  def perform(transcode)
    return if transcode.ready? && transcode.media_file.current_transcode_id == transcode.id

    Video::Storage.default.delete_prefix(transcode.output_prefix)
  end
end
