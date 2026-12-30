# frozen_string_literal: true

# Specs tagged :rabbitmq talk to the real broker (docker compose up -d
# rabbitmq) and need TRANSCRIPT_EVENTS_ENABLED semantics turned on for the
# duration of the example, since the initializer forces it off in test.
RSpec.configure do |config|
  config.around(:each, :rabbitmq) do |example|
    settings = Rails.configuration.x.transcript_events
    saved = settings.dup
    settings.enabled = true
    example.run
  ensure
    settings.replace(saved)
    RabbitConnection.close # it would keep the settings it was opened with
  end
end
