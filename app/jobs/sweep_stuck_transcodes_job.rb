# frozen_string_literal: true

require "sidekiq/api"

# Recovers work the queue lost: a process killed mid-slice, or a job dropped
# by a Redis failover. Sidekiq retries only run while the process is alive, so
# a job that vanished with its process is found here, from the database: a
# slice still "encoding" long past its deadline, or "pending" far longer than
# the queue's wait. It is reset to pending and handed out again, or failed
# after MAX_ATTEMPTS. Runs every 5 minutes (config/schedule.yml).
class SweepStuckTranscodesJob < ApplicationJob
  MAX_ATTEMPTS = 5
  ENCODE_FACTOR = 10
  ENCODE_PADDING = 5.minutes
  PENDING_GRACE = 10.minutes
  STAGE_TIMEOUT = 15.minutes
  TRANSCODE_QUEUES = %w[transcode_priority transcode].freeze

  queue_as :maintenance

  def self.encoding_deadline(chunk)
    (chunk.duration_seconds * ENCODE_FACTOR).seconds + ENCODE_PADDING
  end

  def perform
    (stuck_encoding + lost_pending).each { |chunk| recover(chunk) }
    sweep_stage("planning", PlanTranscodeJob)
    sweep_stage("assembling", AssembleTranscodeJob)
  end

  private

  def in_flight
    TranscodeChunk.joins(:transcode).merge(Transcode.encoding).includes(:transcode)
  end

  # The deadline depends on each slice's length, so it is computed in SQL and
  # only stuck rows come back.
  def stuck_encoding
    in_flight.encoding.where(<<~SQL.squish, ENCODE_FACTOR, ENCODE_PADDING.to_i).to_a
      transcode_chunks.started_at IS NULL OR
      transcode_chunks.started_at < NOW() - make_interval(secs => transcode_chunks.duration_seconds * ? + ?)
    SQL
  end

  # A pending slice may just be waiting in a long queue, so it only counts as
  # lost once it is older than the longest current wait plus a grace period.
  def lost_pending
    cutoff = (queue_latency.seconds + PENDING_GRACE).ago
    in_flight.pending.where(transcode_chunks: { updated_at: ...cutoff }).to_a
  end

  def queue_latency
    TRANSCODE_QUEUES.map { |name| Sidekiq::Queue.new(name).latency }.max
  end

  # Back to pending (with a fresh updated_at) before re-queueing, so the next
  # sweep judges it by the pending rule and doesn't queue a second copy while
  # this one waits in line.
  def recover(chunk)
    if chunk.attempts >= MAX_ATTEMPTS
      chunk.fail!("gave up after #{MAX_ATTEMPTS} attempts")
    else
      chunk.update!(status: "pending", updated_at: Time.current)
      chunk.job_class.perform_later(chunk)
    end
  end

  def sweep_stage(status, job_class)
    Transcode.where(status:).where(updated_at: ...STAGE_TIMEOUT.ago).find_each do |transcode|
      transcode.touch
      job_class.perform_later(transcode)
    end
  end
end
