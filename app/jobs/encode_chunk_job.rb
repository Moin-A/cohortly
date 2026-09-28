# frozen_string_literal: true

# Encodes one video slice: a single ffmpeg run reads only this slice's time
# range from the original, encodes every rendition, and the segments are
# uploaded under the transcode's output prefix. Safe to run twice: output keys
# are fixed and the fan-in counts each chunk once.
class EncodeChunkJob < ApplicationJob
  RETRY_ATTEMPTS = 3
  TIMEOUT_FACTOR = 10
  TIMEOUT_PADDING = 2.minutes

  queue_as { arguments.first.transcode.queue_name }

  retry_on Video::TranscodeError, Video::StorageUnavailable,
           attempts: RETRY_ATTEMPTS, wait: :polynomially_longer do |job, error|
    job.arguments.first.fail!(error.message)
  end

  def perform(chunk)
    transcode = chunk.transcode
    return unless transcode.encoding? && !chunk.done?

    chunk.start!
    storage = Video::Storage.default
    Dir.mktmpdir("chunk") do |dir|
      Video::Runner.run!(command(transcode, chunk, storage, dir),
                         timeout: chunk.duration_seconds * TIMEOUT_FACTOR + TIMEOUT_PADDING)
      durations = segment_durations(transcode, chunk, dir)
      Dir.glob(File.join(dir, "stream_*", "*.ts")).sort.each do |path|
        storage.upload_hls_file("#{transcode.output_prefix}#{path.delete_prefix("#{dir}/")}", path)
      end
      transcode.complete_piece!(chunk, segment_durations: durations)
    end
  end

  private

  def command(transcode, chunk, storage, dir)
    Video::ChunkCommand.build(
      input: storage.url_for(transcode.source_key), output_dir: dir,
      start: chunk.start_seconds, duration: chunk.duration_seconds,
      encoder: Video::EncoderSelector.call, probe: transcode.probe_result,
      threads: Rails.configuration.x.transcode.ffmpeg_threads
    )
  end

  # Every rendition cuts at the same forced keyframes, so the first one's
  # playlist speaks for all. A wrong count would break global numbering, so
  # every slice but the last must match exactly. The last slice may absorb a
  # tail too short to hold a frame (e.g. 12.012 s at 29.97 fps), leaving its
  # planned final segment empty; the verifier still checks total duration.
  def segment_durations(transcode, chunk, dir)
    rendition = Video::Renditions.for_probe(transcode.probe_result).first
    playlist = File.join(dir, Video::Playlists.stream_dir(rendition), Video::Playlists::INDEX)
    durations = Video::Playlists.durations(File.read(playlist))
    expected = Video::SlicePlan.segment_count(chunk.duration_seconds)
    return durations if durations.size == expected
    return durations if durations.size == expected - 1 && durations.any? && last_slice?(transcode, chunk)

    raise Video::TranscodeError, "slice #{chunk.index} produced #{durations.size} segments, expected #{expected}"
  end

  def last_slice?(transcode, chunk)
    chunk.index == transcode.chunks.video.maximum(:index)
  end
end
