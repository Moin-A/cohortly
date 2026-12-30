# frozen_string_literal: true

# Sends an assignment's published text to the embeddings service, over
# RabbitMQ, so students' questions can be answered from it too. Reads the text
# when it runs, so a late retry still sends the latest version.
class NotifyAssignmentPublishedJob < ApplicationJob
  queue_as :default

  discard_on ActiveJob::DeserializationError # the assignment has been deleted

  retry_on Video::NotificationError, attempts: Globals::ASSIGNMENT_NOTIFY_ATTEMPTS, wait: :polynomially_longer do |job, error|
    Rails.logger.warn("Could not send assignment #{job.arguments.first.id} to the embeddings service: #{error.message}")
  end

  def perform(assignment)
    return unless Rails.configuration.x.transcript_events.enabled

    activity = assignment.activity
    body = { activity_id: activity.id, chapter_id: activity.chapter_id, title: activity.title, html: assignment.published_instructions }
    Video::TranscriptEvents.publish(Video::TranscriptEvents::ASSIGNMENT_PUBLISHED_ROUTING_KEY, body)
  end
end
