# frozen_string_literal: true

module LiveSessions
  # Opens a recording of a live class, for the teacher's browser to send. A
  # class has more than one when the teacher's page was reloaded: the earlier
  # ones are saved with what they have, after a moment for their last part.
  # Returns the MediaFile, or nil if the class isn't live.
  class Record
    def self.call(live_session, content_type:)
      return unless live_session.live?

      unfinished = live_session.recordings.recording.to_a
      recording = MediaFile.start_recording!(user: live_session.cohort.teacher, live_session:, content_type:)
      unfinished.each { |earlier| FinishRecordingJob.set(wait: Globals::RECORDING_LAST_PART_GRACE).perform_later(earlier) }
      recording
    end
  end
end
