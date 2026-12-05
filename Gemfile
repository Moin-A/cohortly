source "https://rubygems.org"

# Bundle edge Rails instead: gem "rails", github: "rails/rails", branch: "main"
gem "rails", "~> 8.1.3"
# The modern asset pipeline for Rails [https://github.com/rails/propshaft]
gem "propshaft"
# Use PostgreSQL as the database for Active Record (row locks drive the transcode fan-in)
gem "pg", "~> 1.6"
# Use the Puma web server [https://github.com/puma/puma]
gem "puma", ">= 5.0"
# Use JavaScript with ESM import maps [https://github.com/rails/importmap-rails]
gem "importmap-rails"
# Hotwire's SPA-like page accelerator [https://turbo.hotwired.dev]
gem "turbo-rails"
# Hotwire's modest JavaScript framework [https://stimulus.hotwired.dev]
gem "stimulus-rails"
# Build JSON APIs with ease [https://github.com/rails/jbuilder]
gem "jbuilder"

# Use Active Model has_secure_password [https://guides.rubyonrails.org/active_model_basics.html#securepassword]
# gem "bcrypt", "~> 3.1.7"

# Windows does not include zoneinfo files, so bundle the tzinfo-data gem
gem "tzinfo-data", platforms: %i[ windows jruby ]

# Use the database-backed adapters for Rails.cache and Action Cable
gem "solid_cache"
gem "solid_cable"

# Background jobs on Redis [https://github.com/sidekiq/sidekiq]
gem "sidekiq", "~> 8.1"
# Cron-style recurring jobs for Sidekiq (the transcode sweeper) [https://github.com/sidekiq-cron/sidekiq-cron]
gem "sidekiq-cron", "~> 2.4"

# RabbitMQ client, for publishing transcript-ready events to the embeddings microservice [https://github.com/ruby-amqp/bunny]
gem "bunny", "~> 2.24", require: false

# Reduces boot times through caching; required in config/boot.rb
gem "bootsnap", require: false

# Deploy this application anywhere as a Docker container [https://kamal-deploy.org]
gem "kamal", require: false

# Add HTTP asset caching/compression and X-Sendfile acceleration to Puma [https://github.com/basecamp/thruster/]
gem "thruster", require: false

# Use Active Storage variants [https://guides.rubyonrails.org/active_storage_overview.html#transforming-images]
gem "image_processing", "~> 1.2"

# Compute Blurhash placeholder strings for uploaded images
gem "blurhash", "~> 0.1"

# S3-compatible storage for video originals and HLS output [https://github.com/aws/aws-sdk-ruby]
gem "aws-sdk-s3", "~> 1.232", require: false

# Flexible authentication solution for Rails [https://github.com/heartcombo/devise]
gem "devise"

# A framework for building reusable, testable & encapsulated view components [https://viewcomponent.org]
gem "view_component"

group :development, :test do
  # See https://guides.rubyonrails.org/debugging_rails_applications.html#debugging-with-the-debug-gem
  gem "debug", platforms: %i[ mri windows ], require: "debug/prelude"

  # Load local settings and secrets (DB_PORT, S3 keys) from .env [https://github.com/bkeepers/dotenv]
  gem "dotenv", "~> 3.2"

  # Audits gems for known security defects (use config/bundler-audit.yml to ignore issues)
  gem "bundler-audit", require: false

  # Static analysis for security vulnerabilities [https://brakemanscanner.org/]
  gem "brakeman", require: false

  # Omakase Ruby styling [https://github.com/rails/rubocop-rails-omakase/]
  gem "rubocop-rails-omakase", require: false

  # RSpec testing framework [https://github.com/rspec/rspec-rails]
  gem "rspec-rails"

  # Acceptance test framework, used here for ViewComponent's render_inline matchers [https://github.com/teamcapybara/capybara]
  gem "capybara"

  # Interactive Ruby debugger/REPL [https://github.com/pry/pry]
  gem "pry-rails"
end

group :development do
  # Use console on exceptions pages [https://github.com/rails/web-console]
  gem "web-console"

  # Preview mail in the browser instead of sending it [https://github.com/ryanb/letter_opener]
  gem "letter_opener"
  gem "letter_opener_web"
end

# Signed access tokens for the React app (Api::*) [https://github.com/jwt/ruby-jwt]
gem "jwt", "~> 3.3"

# GraphQL API for the React app (/graphql) [https://graphql-ruby.org]
gem "graphql", "~> 2.6"
