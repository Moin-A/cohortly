# frozen_string_literal: true

namespace :video_storage do
  desc "Create the video bucket (RustFS locally)"
  task setup: :environment do
    storage = Video::Storage.default
    storage.ensure_bucket!
    puts "Bucket #{storage.bucket} ready"
  end
end
