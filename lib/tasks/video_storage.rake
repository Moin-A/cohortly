# frozen_string_literal: true

namespace :video_storage do
  desc "Create the video bucket and let the React app's pages upload and play class recordings"
  task setup: :environment do
    storage = Video::Storage.default
    app_url = Rails.configuration.x.app_url
    storage.ensure_bucket!
    storage.allow_browser_access!(app_url)
    puts "Bucket #{storage.bucket} ready; #{app_url} can upload to it and play from it"
  end
end
