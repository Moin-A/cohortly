# frozen_string_literal: true

# Tells the transcript/embeddings microservice, over RabbitMQ, that a video's
# captions are ready. Only counts as done once the broker durably confirms
# the publish; anything else re-raises so Sidekiq retries. Captions are
# optional, so this never touches the video's own status.
class NotifyTranscriptReadyJob < ApplicationJob
  RETRY_ATTEMPTS = 5

  queue_as :default

  retry_on Video::NotificationError, attempts: RETRY_ATTEMPTS, wait: :polynomially_longer do |job, error|
    Rails.logger.warn("Could not notify the transcript microservice for transcode #{job.arguments.first.id}: #{error.message}")
  end

  def perform(transcode)
    return if transcode.transcript_notified_at.present?
    return unless Rails.configuration.x.transcript_events.enabled

    storage = Video::Storage.default
    index_key = "#{transcode.output_prefix}#{Video::Captions::DIR}/#{Video::Playlists::INDEX}"
    return unless storage.exist?(index_key)

    vtt_key = "#{transcode.output_prefix}#{Video::Captions::DIR}/#{Video::Captions::FILE}"
    body = { media_file_id: transcode.media_file_id, transcode_id: transcode.id, chapter_id: chapter_id(transcode),
             language: Rails.configuration.x.transcription.language, captions_url: storage.url_for(vtt_key) }
    Video::TranscriptEvents.publish(Video::TranscriptEvents::READY_ROUTING_KEY, body)
    transcode.update!(transcript_notified_at: Time.current)
  end

  private

  # The chapter its class was planned in; nil for a class that wasn't planned.
  def chapter_id(transcode) = transcode.media_file.live_session&.activity&.chapter_id
end
