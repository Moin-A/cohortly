# frozen_string_literal: true

# Specs tagged :fake_video_storage exercise the same Video::Storage-shaped
# interface as :video_storage specs, but in-process with no real S3-compatible
# server — for specs whose production code path never asks an external
# process (ffmpeg/ffprobe) to fetch a byte-servable URL, so a plain in-memory
# double is faithful to what's actually being verified.
class FakeVideoStorage
  Entry = Struct.new(:body, :tags)

  def initialize
    @objects = {}
    @uploads = {}
  end

  def put(key, body, content_type: nil, storage_class: nil)
    @objects[key] = Entry.new(body.respond_to?(:read) ? body.read : body.to_s, {})
  end

  def put_hls(key, body) = put(key, body)

  def upload_file(key, path, content_type: nil)
    put(key, File.binread(path))
  end

  def upload_hls_file(key, path) = upload_file(key, path)

  def read(key) = @objects.fetch(key).body

  def download(key, path)
    FileUtils.mkdir_p(File.dirname(path))
    File.binwrite(path, read(key))
  end

  def exist?(key) = @objects.key?(key)

  def list(prefix) = @objects.keys.select { |key| key.start_with?(prefix) }.sort

  def delete_prefix(prefix) = @objects.reject! { |key, _| key.start_with?(prefix) }

  def tag(key, tags) = @objects.fetch(key).tags.replace(tags.transform_keys(&:to_s).transform_values(&:to_s))

  def tags(key) = @objects.fetch(key).tags

  def url_for(key, expires_in: nil) = "https://fake-video-storage.test/#{key}"

  def urls_for(keys, expires_in:) = keys.map { |key| url_for(key) }

  # Multipart uploads. A real browser PUTs parts to the signed URLs; specs call
  # upload_part instead.
  def start_multipart_upload(key, content_type:)
    SecureRandom.hex(8).tap { |upload_id| @uploads[upload_id] = { key:, parts: {} } }
  end

  def part_upload_url(key, upload_id:, part_number:)
    "https://fake-video-storage.test/#{key}?uploadId=#{upload_id}&partNumber=#{part_number}"
  end

  def upload_part(upload_id, part_number, body) = @uploads.fetch(upload_id)[:parts][part_number] = body

  def open_upload?(upload_id) = @uploads.key?(upload_id)

  def complete_multipart_upload(key, upload_id:)
    parts = @uploads.fetch(upload_id)[:parts]
    raise Video::Storage::NoParts, "no parts were uploaded to #{key}" if parts.empty?

    put(key, parts.sort.map(&:last).join)
    @uploads.delete(upload_id)
  end

  def abort_multipart_upload(key, upload_id:) = @uploads.delete(upload_id)
end

module FakeVideoStorageHelper
  def video_storage
    @video_storage ||= FakeVideoStorage.new
  end
end

RSpec.configure do |config|
  config.include FakeVideoStorageHelper, :fake_video_storage
  config.before(:each, :fake_video_storage) { allow(Video::Storage).to receive(:default).and_return(video_storage) }
end
