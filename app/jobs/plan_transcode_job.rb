# frozen_string_literal: true

# Divides a video into slices on paper: probes it (remuxing unindexed
# containers first), grabs the poster, writes one row per slice plus one for
# the audio track, and hands them out. No pixels are encoded here.
class PlanTranscodeJob < ApplicationJob
  RETRY_ATTEMPTS = 3

  queue_as :default

  retry_on Video::TranscodeError, Video::StorageUnavailable,
           attempts: RETRY_ATTEMPTS, wait: :polynomially_longer do |job, error|
    job.arguments.first.fail!(error.message)
  end

  discard_on Video::InvalidInput do |job, error|
    job.arguments.first.fail!(error.message)
  end

  def perform(transcode)
    return unless transcode.planning?

    storage = Video::Storage.default
    first_look = Video::Probe.call(storage.url_for(transcode.source_key), require_duration: false)
    transcode.update!(source_key: remux(storage, transcode.source_key)) if first_look.remux_needed?

    source_url = storage.url_for(transcode.source_key)
    probe = Video::Probe.call(source_url)
    transcode.media_file.apply_poster!(Video::PosterExtractor.call(source_url, duration: probe.duration))

    jobs = write_plan(transcode, probe)
    ActiveJob.perform_all_later(jobs)
  end

  private

  def remux(storage, key)
    mezzanine_key = "#{File.dirname(key)}/#{Video::Remuxer::MEZZANINE_NAME}"
    Dir.mktmpdir("remux") do |dir|
      path = File.join(dir, Video::Remuxer::MEZZANINE_NAME)
      Video::Remuxer.call(storage.url_for(key), path)
      storage.upload_file(mezzanine_key, path, content_type: Video::Remuxer::CONTENT_TYPE)
    end
    mezzanine_key
  end

  # Rows and status change together, so a crash leaves either no plan or a
  # complete one (the sweeper re-runs planning in the first case).
  def write_plan(transcode, probe)
    slices = Video::SlicePlan.call(duration: probe.duration, slice_seconds: Transcode.slice_seconds)
    Transcode.transaction do
      transcode.chunks.delete_all
      pieces = slices.each_with_index.map do |(start, length), index|
        transcode.chunks.create!(index:, kind: "video", start_seconds: start, duration_seconds: length)
      end
      if probe.audio?
        pieces << transcode.chunks.create!(index: slices.size, kind: "audio", start_seconds: 0,
                                           duration_seconds: probe.audio_duration)
      end
      transcode.update!(duration: probe.duration, audio_duration: probe.audio_duration, width: probe.width,
                        height: probe.height, has_audio: probe.audio?,
                        pieces_total: pieces.size, pieces_done: 0, status: "encoding")
      transcode.media_file.update!(duration: probe.duration)
      pieces.map { |piece| piece.job_class.new(piece) }
    end
  end
end
