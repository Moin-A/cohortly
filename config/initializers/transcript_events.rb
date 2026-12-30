# frozen_string_literal: true

# RabbitMQ connection for publishing domain events (a video's transcript is
# ready, an assignment was published) to the transcript/embeddings microservice. Off unless
# TRANSCRIPT_EVENTS_ENABLED=true, and never on in tests, so specs stub
# Video::TranscriptEvents instead of touching a real broker.
Rails.application.configure do
  config.x.transcript_events.amqp_url = ENV.fetch("RABBITMQ_URL", "amqp://guest:guest@localhost:5672")
  config.x.transcript_events.exchange = ENV.fetch("TRANSCRIPT_EVENTS_EXCHANGE", "cohortly.events")
  config.x.transcript_events.enabled = ENV["TRANSCRIPT_EVENTS_ENABLED"] == "true" && !Rails.env.test?
end

# Development reloads code after an edit; the connection belongs to the old code.
Rails.application.reloader.before_class_unload { RabbitConnection.close }
