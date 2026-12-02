# frozen_string_literal: true

# Joins the pieces: writes each rendition's playlist from the recorded segment
# durations, the audio playlist, and the master last. Then verifies, marks the
# video ready, tags the original for lifecycle deletion, and cleans up
# superseded attempts.
class AssembleTranscodeJob < ApplicationJob
  RETRY_ATTEMPTS = 3

  queue_as :default

  retry_on Video::StorageUnavailable, attempts: RETRY_ATTEMPTS, wait: :polynomially_longer do |job, error|
    job.arguments.first.fail!(error.message)
  end

  # Broken output won't fix itself; keep the original (untagged) for a look.
  discard_on Video::VerificationError do |job, error|
    job.arguments.first.fail!("verification failed: #{error.message}")
  end

  def perform(transcode)
    return unless transcode.assembling?

    storage = Video::Storage.default
    write_playlists(transcode, storage)
    Video::Verifier.call(transcode, storage:)
    return unless transcode.finish!

    [ transcode.source_key, transcode.media_file.source_key ].compact.uniq.each do |key|
      storage.tag(key, Video::Storage::TRANSCODED_TAG)
    end
    transcode.media_file.transcodes.superseded.find_each { |old| CleanupTranscodeJob.perform_later(old) }
  end

  private

  def write_playlists(transcode, storage)
    probe = transcode.probe_result
    renditions = Video::Renditions.for_probe(probe)
    prefix = transcode.output_prefix
    media = Video::Playlists.media(transcode.video_segment_durations)

    renditions.each do |rendition|
      storage.put_hls("#{prefix}#{Video::Playlists.stream_dir(rendition)}/#{Video::Playlists::INDEX}", media)
    end
    if probe.audio?
      audio = Video::Playlists.media(transcode.audio_segment_durations)
      storage.put_hls("#{prefix}#{Video::Playlists::AUDIO_DIR}/#{Video::Playlists::INDEX}", audio)
    end
    storage.put_hls(transcode.master_key,
                    Video::Playlists.master(renditions, probe, subtitles: captions_language(transcode, storage)))
  end

  # Captions exist if the audio job finished writing them (its playlist is written last).
  def captions_language(transcode, storage)
    index = "#{transcode.output_prefix}#{Video::Captions::DIR}/#{Video::Playlists::INDEX}"
    Rails.configuration.x.transcription.language if storage.exist?(index)
  end
end
