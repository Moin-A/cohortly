# frozen_string_literal: true

# Specs tagged :video_storage talk to RustFS (docker compose up -d). The test
# bucket is created and emptied once per run, so leftovers from earlier runs
# (media ids repeat after db resets) can't confuse listings.
module VideoStorageHelper
  def self.prepare!
    return if @prepared

    storage = Video::Storage.default
    raise "Refusing to empty non-test bucket #{storage.bucket}" unless storage.bucket.end_with?("-test")

    storage.ensure_bucket!
    storage.delete_prefix("")
    @prepared = true
  rescue Video::StorageUnavailable => e
    raise "RustFS is not reachable (#{e.message}). Start it with: docker compose up -d"
  end

  def video_storage = Video::Storage.default
end

RSpec.configure do |config|
  config.include VideoStorageHelper, :video_storage
  config.before(:each, :video_storage) { VideoStorageHelper.prepare! }
end
