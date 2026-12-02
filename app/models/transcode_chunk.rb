# frozen_string_literal: true

# One piece of a transcode: a video time slice, or the whole audio track. A
# job carries only this row's id; the row carries the range and the outcome.
class TranscodeChunk < ApplicationRecord
  belongs_to :transcode

  enum :kind, { video: "video", audio: "audio" }
  enum :status, { pending: "pending", encoding: "encoding", done: "done", failed: "failed" }, default: "pending"

  def start!
    update!(status: "encoding", attempts: attempts + 1, started_at: Time.current, error: nil)
  end

  def fail!(reason)
    update!(status: "failed", error: reason, finished_at: Time.current)
    transcode.fail!("#{kind} piece #{index} failed: #{reason}")
  end

  def job_class = audio? ? EncodeAudioJob : EncodeChunkJob
end
