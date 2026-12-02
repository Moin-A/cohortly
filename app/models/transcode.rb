# frozen_string_literal: true

# One attempt at turning a media file's video into HLS. The row, not the job
# queue, is the source of truth: chunk jobs can be lost or delivered twice,
# and this record (with its chunks) still says exactly what is done.
class Transcode < ApplicationRecord
  STATUSES = %w[planning encoding assembling ready failed superseded].freeze
  ACTIVE = %w[planning encoding assembling].freeze
  # Slices of videos shorter than this go to a higher-weight queue, so a long
  # upload can't hold up short ones.
  PRIORITY_MAX_DURATION = 10.minutes

  belongs_to :media_file
  has_many :chunks, -> { order(:index) }, class_name: "TranscodeChunk", inverse_of: :transcode, dependent: :delete_all

  enum :status, STATUSES.index_by(&:itself), default: "planning"

  def self.slice_seconds = Rails.configuration.x.transcode.slice_seconds

  def queue_name
    duration.to_f < PRIORITY_MAX_DURATION ? "transcode_priority" : "transcode"
  end

  def output_prefix = "media/#{media_file_id}/hls/#{id}/"
  def master_key = "#{output_prefix}#{Video::Playlists::MASTER}"

  # Rebuilds what planning probed, so later stages never probe again.
  def probe_result
    Video::Probe::Result.new(duration:, width:, height:, audio: has_audio, audio_duration:,
                             format_name: Video::Probe::PLANNED_FORMAT)
  end

  def video_segment_durations = chunks.video.flat_map(&:segment_durations)
  def audio_segment_durations = chunks.audio.first&.segment_durations || []

  # Marks one piece (a video slice or the audio track) done and bumps the
  # counter in one transaction. The chunk update is guarded, so a duplicate
  # delivery changes nothing; the counter update is a single row write, so
  # PostgreSQL serializes concurrent completers and exactly one sees the total.
  # Returns true only for that one call, which also enqueues assembly.
  def complete_piece!(chunk, segment_durations:)
    last = false
    self.class.transaction do
      now = Time.current
      changed = TranscodeChunk.where(id: chunk.id).where.not(status: "done")
                              .update_all(status: "done", segment_durations:, finished_at: now, error: nil, updated_at: now)
      next if changed.zero?

      # exec_query (not select_one) so the query cache can never answer it.
      row = self.class.connection.exec_query(self.class.sanitize_sql_array([ <<~SQL.squish, id ]), "Transcode fan-in").first
        UPDATE transcodes SET pieces_done = pieces_done + 1, updated_at = NOW()
        WHERE id = ? RETURNING pieces_done, pieces_total
      SQL
      next unless row["pieces_done"].to_i == row["pieces_total"].to_i

      last = self.class.where(id:, status: "encoding").update_all(status: "assembling", updated_at: now) == 1
    end
    AssembleTranscodeJob.perform_later(self) if last
    last
  end

  def fail!(reason)
    changed = self.class.where(id:, status: ACTIVE)
                        .update_all(status: "failed", failure_reason: reason, finished_at: Time.current, updated_at: Time.current)
    return false if changed.zero?

    reload
    media_file.transcode_failed!(self, reason)
    true
  end

  def finish!
    changed = self.class.where(id:, status: "assembling")
                        .update_all(status: "ready", finished_at: Time.current, updated_at: Time.current)
    return false if changed.zero?

    reload
    media_file.transcode_ready!(self)
    true
  end
end
