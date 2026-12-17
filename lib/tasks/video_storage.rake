# frozen_string_literal: true

namespace :video_storage do
  desc "Create the video bucket and let the React app's pages upload class recordings to it"
  task setup: :environment do
    storage = Video::Storage.default
    app_url = Rails.configuration.x.app_url
    storage.ensure_bucket!
    storage.allow_browser_uploads!(app_url)
    puts "Bucket #{storage.bucket} ready; #{app_url} can upload to it"
  end
end
