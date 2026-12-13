# frozen_string_literal: true

require "rails_helper"
require "bunny"

RSpec.describe Video::TranscriptEvents, :rabbitmq do
  # Reads back whatever was published, straight from the real broker, so this
  # proves the message actually landed durably, not just that publish didn't raise.
  def consume_one(routing_key)
    connection = Bunny.new(Rails.configuration.x.transcript_events.amqp_url)
    connection.start
    channel = connection.create_channel
    # passive: true only checks the queue exists — it doesn't try to
    # (re)assert arguments, so this can't conflict with what publish declared.
    queue = channel.queue(routing_key.tr(".", "_"), durable: true, passive: true)
    _delivery_info, _properties, payload = queue.pop # acknowledged as it's taken
    queue.delete
    payload
  ensure
    begin
      connection&.close
    rescue Bunny::Exception, IOError, SystemCallError, Timeout::Error
      nil
    end
  end

  it "publishes a durable message a consumer can read back" do
    # Its own routing key (and so its own queue): the real transcript.ready
    # queue may have the embeddings service consuming it, which would take
    # the message before this spec reads it.
    routing_key = "#{described_class::READY_ROUTING_KEY}.spec-#{SecureRandom.hex(4)}"
    described_class.publish(routing_key, { media_file_id: 1, transcode_id: 2 })

    payload = consume_one(routing_key)

    expect(JSON.parse(payload)).to eq("media_file_id" => 1, "transcode_id" => 2)
  end

  it "raises NotificationError instead of hanging when nothing is listening on that host" do
    broken = Rails.configuration.x.transcript_events.amqp_url
    Rails.configuration.x.transcript_events.amqp_url = "amqp://guest:guest@127.0.0.1:1"

    expect { described_class.publish(described_class::READY_ROUTING_KEY, {}) }
      .to raise_error(Video::NotificationError)
  ensure
    Rails.configuration.x.transcript_events.amqp_url = broken
  end
end
