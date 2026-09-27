# frozen_string_literal: true

# Sidekiq reads REDIS_URL. Recurring jobs live in config/schedule.yml and are
# (re)loaded when a Sidekiq process starts, so the file is the only place to
# change them.
Sidekiq.configure_server do |config|
  config.on(:startup) do
    schedule = YAML.load_file(Rails.root.join("config/schedule.yml")) || {}
    Sidekiq::Cron::Job.load_from_hash!(schedule)
  end
end
