# frozen_string_literal: true

namespace :video_storage do
  desc "Create the video bucket (RustFS locally) and let the app's pages upload to it"
  task setup: :environment do
    storage = Video::Storage.default
    storage.ensure_bucket!
    origins = Rails.configuration.x.video_storage.upload_origins
    storage.allow_browser_uploads!(origins)
    puts "Bucket #{storage.bucket} ready; browser uploads allowed from #{origins.join(", ")}"
  end
end
