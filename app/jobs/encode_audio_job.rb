# frozen_string_literal: true

# Encodes the whole audio track once (stereo AAC, HLS segments). Audio is
# cheap, and one pass avoids clicks at slice boundaries. When captions are
# switched on it also transcribes the audio here, before reporting done, so
# assembly can publish the captions together with the video.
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
      add_captions(transcode, chunk, storage, dir, audio_dir)
      transcode.complete_piece!(chunk, segment_durations: durations)
    end
  end

  private

  # Captions are optional: whatever goes wrong here, the video still finishes.
  def add_captions(transcode, chunk, storage, dir, audio_dir)
    return unless Rails.configuration.x.transcription.enabled

    pcm = File.join(dir, "captions.pcm")
    Video::Runner.run!(Video::AudioCommand.pcm(input: storage.url_for(transcode.source_key), output: pcm),
                       timeout: chunk.duration_seconds + TIMEOUT_PADDING)
    cues = Video::Captions.cues(Video::Transcriber.default.transcribe_file(pcm))
    return Rails.logger.info("Captions: no speech found for transcode #{transcode.id}") if cues.empty?

    prefix = "#{transcode.output_prefix}#{Video::Captions::DIR}/"
    first_pts = Video::Captions.first_pts(File.join(audio_dir, Video.segment_name(0)))
    storage.put_hls("#{prefix}#{Video::Captions::FILE}", Video::Captions.vtt(cues, first_pts))
    # The playlist goes last: assembly treats its presence as "captions are complete".
    storage.put_hls("#{prefix}#{Video::Playlists::INDEX}", Video::Captions.playlist(transcode.duration))
    NotifyTranscriptReadyJob.perform_later(transcode)
  rescue StandardError => e
    Rails.logger.warn("Captions skipped for transcode #{transcode.id}: #{e.class}: #{e.message}")
  end
end
