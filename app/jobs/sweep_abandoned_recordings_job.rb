# frozen_string_literal: true

# Discards browser recordings whose page stopped sending parts (tab closed,
# laptop asleep, connection lost) and aborts their S3 uploads, so unfinished
# parts don't sit on the disk forever. Every part signed touches updated_at,
# so a live recording never looks idle this long. Runs every 15 minutes
# (config/schedule.yml).
class SweepAbandonedRecordingsJob < ApplicationJob
  ABANDON_AFTER = 1.hour

  queue_as :maintenance

  def perform
    MediaFile.recording.where(updated_at: ...ABANDON_AFTER.ago).find_each(&:discard_recording!)
  end
end
