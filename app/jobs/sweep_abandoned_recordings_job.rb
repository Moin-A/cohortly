# frozen_string_literal: true

# Saves recordings whose page stopped sending parts without finishing: the
# laptop crashed, or the tab was closed. Each part signed touches updated_at,
# so one that's still going never looks idle this long. Runs every 15 minutes
# (config/schedule.yml).
class SweepAbandonedRecordingsJob < ApplicationJob
  queue_as :maintenance

  def perform
    idle = MediaFile.where(updated_at: ...Globals::RECORDING_ABANDONED_AFTER.ago)
    # Interrupted while its parts were being joined: start that again.
    idle.uploading.update_all(status: "recording")
    idle.recording.find_each { |media_file| FinishRecordingJob.perform_later(media_file) }
  end
end
