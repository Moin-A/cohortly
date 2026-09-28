# frozen_string_literal: true

# Encodes the whole audio track once (stereo AAC, HLS segments). Audio is
# cheap, and one pass avoids clicks at slice boundaries.
class EncodeAudioJob < ApplicationJob
  RETRY_ATTEMPTS = 3
  TIMEOUT_PADDING = 10.minutes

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
    Dir.mktmpdir("audio") do |dir|
      audio_dir = File.join(dir, Video::Playlists::AUDIO_DIR)
      FileUtils.mkdir_p(audio_dir)
      Video::Runner.run!(Video::AudioCommand.build(input: storage.url_for(transcode.source_key), output_dir: dir),
                         timeout: chunk.duration_seconds + TIMEOUT_PADDING)
      durations = Video::Playlists.durations(File.read(File.join(audio_dir, Video::Playlists::INDEX)))
      Dir.glob(File.join(audio_dir, "*.ts")).sort.each do |path|
        storage.upload_hls_file("#{transcode.output_prefix}#{Video::Playlists::AUDIO_DIR}/#{File.basename(path)}", path)
      end
      transcode.complete_piece!(chunk, segment_durations: durations)
    end
  end
end
