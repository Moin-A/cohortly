# frozen_string_literal: true

# A MediaFile recorded in the browser (MediaRecorder) and sent to storage in
# parts while recording, or a video file sent the same way. Rails never carries
# the video: it opens the upload, signs a URL for each part, and joins the
# parts at the end.
#
# recording (parts arriving) → uploading (being joined) → processing
# (MediaFile#start_transcode!) → ready or failed
module BrowserRecording
  extend ActiveSupport::Concern

  # What browsers record: WebM in Chrome and Firefox, MP4 in Safari. And MOV,
  # what iPhones and Macs record.
  EXTENSIONS = { "video/webm" => "webm", "video/mp4" => "mp4", "video/quicktime" => "mov" }.freeze

  class UnsupportedType < StandardError; end
  # It's being joined or is finished: no more parts.
  class Closed < StandardError; end

  class_methods do
    # content_type may carry codecs ("video/webm;codecs=vp8,opus"); only the
    # type is kept.
    def start_recording!(user:, content_type:, live_session: nil)
      type = content_type.to_s.split(";").first.to_s.strip.downcase
      extension = EXTENSIONS.fetch(type) { raise UnsupportedType, "can't record #{type.inspect}" }

      source_key = "uploads/recordings/#{SecureRandom.uuid}/recording.#{extension}"
      upload_id = Video::Storage.default.start_multipart_upload(source_key, content_type: type)
      create!(user:, live_session:, status: "recording", content_type: type, source_key:, upload_id:)
    end
  end

  # Where the browser PUTs one part. Touching updated_at shows the recording
  # is still going (SweepAbandonedRecordingsJob).
  def recording_part_url(part_number)
    raise Closed unless recording?

    touch
    Video::Storage.default.part_upload_url(source_key, upload_id:, part_number:)
  end

  # Joins the parts and starts the transcode. Safe to call again, or twice at
  # once: only one caller gets to do it. If storage is down it's left as it
  # was, to try again. A recording without any parts is deleted.
  def finish_recording!
    return unless claim_for_joining

    Video::Storage.default.complete_multipart_upload(source_key, upload_id:)
    update!(upload_id: nil)
    start_transcode!(source_key)
  rescue Video::Storage::NoParts
    discard_recording!
  rescue Video::StorageUnavailable
    update!(status: "recording")
    raise
  end

  def discard_recording!
    Video::Storage.default.abort_multipart_upload(source_key, upload_id:)
    destroy!
  end

  private

  def claim_for_joining
    claimed = self.class.recording.where(id:).update_all(status: "uploading", updated_at: Time.current)
    reload
    claimed == 1
  end
end
