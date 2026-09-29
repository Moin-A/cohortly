# frozen_string_literal: true

require "bunny"
require "json"

module Video
  # Publishes domain events about a video's transcript to RabbitMQ, for the
  # transcript/embeddings microservice to consume. The exchange and a durable
  # queue (one per routing key) are declared here, idempotently, so a message
  # is never lost even if the consumer hasn't started yet. Success means
  # RabbitMQ durably accepted the publish (a confirm), not that the consumer
  # has processed it — that decoupling is the point of using a broker at all.
  module TranscriptEvents
    READY_ROUTING_KEY = "transcript.ready"
    CONFIRM_TIMEOUT = 10

    module_function

    def publish(routing_key, body)
      with_channel(routing_key) do |channel, exchange|
        channel.confirm_select
        exchange.publish(JSON.generate(body), routing_key:, persistent: true)
        raise NotificationError, "RabbitMQ did not confirm the publish" unless channel.wait_for_confirms
      end
    rescue Bunny::Exception, IOError, SystemCallError, Timeout::Error => e
      raise NotificationError, "#{e.class}: #{e.message}"
    end

    def with_channel(routing_key)
      connection = Bunny.new(Rails.configuration.x.transcript_events.amqp_url)
      connection.start
      channel = connection.create_channel
      exchange = channel.topic(Rails.configuration.x.transcript_events.exchange, durable: true)
      queue = channel.queue(routing_key.tr(".", "_"), durable: true)
      queue.bind(exchange, routing_key:)
      yield channel, exchange
    ensure
      # A slow/failed close must never mask a publish that already succeeded
      # (or override the real failure with a less useful one).
      begin
        connection&.close
      rescue Bunny::Exception, IOError, SystemCallError, Timeout::Error
        nil
      end
    end
  end
end
