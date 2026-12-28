# frozen_string_literal: true

require "bunny"

# This process's one connection to RabbitMQ, opened when it's first needed and
# shared by its threads. Channels can't be shared, so each caller gets its own:
#
#   RabbitConnection.new_connection { |channel| ... }
#
# A connection that has dropped is replaced on the next call.
module RabbitConnection
  attr_accessor :connection
  LOCK = Mutex.new

  class << self
    def new_connection
      channel = open_channel
      yield channel
    ensure
      channel.close if channel&.open?
    end

    def open_channel
      unless @connection&.open?
        discard
        @connection ||= Bunny.new(Rails.configuration.x.transcript_events.amqp_url)
        @connection.start
      end
      @connection.create_channel
    end

    def close = discard

    def discard
      @connection&.close(false)
    ensure
      @connection = nil
    end
  end
end
