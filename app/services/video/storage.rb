# frozen_string_literal: true

require "aws-sdk-s3"
require "fileutils"

module Video
  # Thin wrapper over the S3 API for originals and HLS output. It talks to
  # S3 directly (not Active Storage) because chunk jobs need presigned URLs for
  # ffmpeg range reads, prefix listing/deletion and object tags. Service and
  # network errors become StorageUnavailable, which jobs retry.
  class Storage
    CONTENT_TYPES = {
      ".m3u8" => "application/vnd.apple.mpegurl",
      ".ts" => "video/mp2t",
      ".vtt" => "text/vtt"
    }.freeze
    TRANSCODED_TAG = { "transcoded" => "true" }.freeze
    DELETE_BATCH = 1000

    # A multipart upload that never received a part.
    class NoParts < StandardError; end

    def self.default
      @default ||= begin
        settings = Rails.configuration.x.video_storage
        new(client: Aws::S3::Client.new(**settings.client_options),
            bucket: settings.bucket,
            hls_storage_class: settings.hls_storage_class)
      end
    end

    def self.reset!
      @default = nil
    end

    attr_reader :bucket

    def initialize(client:, bucket:, hls_storage_class: nil)
      @client = client
      @bucket = bucket
      @hls_storage_class = hls_storage_class
    end

    def ensure_bucket!
      guard do
        @client.head_bucket(bucket:)
      rescue Aws::S3::Errors::NotFound, Aws::S3::Errors::NoSuchBucket
        @client.create_bucket(bucket:)
      end
    end

    def put(key, body, content_type:, storage_class: nil)
      guard { @client.put_object(bucket:, key:, body:, content_type:, **{ storage_class: }.compact) }
    end

    # Playlists and segments: content type from the extension, stored in the
    # HLS storage class (Intelligent-Tiering in production).
    def put_hls(key, body)
      put(key, body, content_type: CONTENT_TYPES.fetch(File.extname(key)), storage_class: @hls_storage_class)
    end

    def upload_hls_file(key, path)
      File.open(path, "rb") { |io| put_hls(key, io) }
    end

    # Multipart-capable upload for large files (originals, mezzanines).
    def upload_file(key, path, content_type:)
      guard { Aws::S3::TransferManager.new(client: @client).upload_file(path.to_s, bucket:, key:, content_type:) }
    end

    def read(key)
      guard { @client.get_object(bucket:, key:).body.read }
    end

    def download(key, path)
      FileUtils.mkdir_p(File.dirname(path))
      guard { @client.get_object(bucket:, key:, response_target: path.to_s) }
    end

    def exist?(key)
      guard do
        @client.head_object(bucket:, key:)
        true
      rescue Aws::S3::Errors::NotFound
        false
      end
    end

    def list(prefix)
      guard do
        @client.list_objects_v2(bucket:, prefix:).each_page.flat_map { |page| page.contents.map(&:key) }
      end
    end

    def delete_prefix(prefix)
      list(prefix).each_slice(DELETE_BATCH) do |keys|
        # S3-compatible servers reject an empty delete list, so only full batches are sent.
        guard { @client.delete_objects(bucket:, delete: { objects: keys.map { |key| { key: } } }) }
      end
    end

    def tag(key, tags)
      tag_set = tags.map { |k, v| { key: k.to_s, value: v.to_s } }
      guard { @client.put_object_tagging(bucket:, key:, tagging: { tag_set: }) }
    end

    def tags(key)
      guard { @client.get_object_tagging(bucket:, key:).tag_set.to_h { |t| [ t.key, t.value ] } }
    end

    # Multipart uploads straight from the browser (BrowserRecording): Rails
    # opens the upload and signs a URL per part; the browser PUTs the parts.
    # Every part but the last must be at least 5 MB.
    def start_multipart_upload(key, content_type:)
      guard { @client.create_multipart_upload(bucket:, key:, content_type:).upload_id }
    end

    def part_upload_url(key, upload_id:, part_number:)
      Aws::S3::Presigner.new(client: @client)
                        .presigned_url(:upload_part, bucket:, key:, upload_id:, part_number:,
                                       expires_in: Globals::RECORDING_PART_URL_TTL.to_i)
    end

    # The list of parts comes from storage, not from the browser. Fine to
    # repeat if an earlier call joined them but we never heard back.
    def complete_multipart_upload(key, upload_id:)
      guard do
        parts = @client.list_parts(bucket:, key:, upload_id:).each_page.flat_map(&:parts).sort_by(&:part_number)
        raise NoParts, "no parts were uploaded to #{key}" if parts.empty?

        @client.complete_multipart_upload(
          bucket:, key:, upload_id:,
          multipart_upload: { parts: parts.map { |part| { part_number: part.part_number, etag: part.etag } } }
        )
      rescue Aws::S3::Errors::NoSuchUpload
        raise unless exist?(key)
      end
    end

    def abort_multipart_upload(key, upload_id:)
      guard do
        @client.abort_multipart_upload(bucket:, key:, upload_id:)
      rescue Aws::S3::Errors::NoSuchUpload
        nil # already joined or aborted
      end
    end

    # Lets pages on this origin PUT parts and read the pieces of a video (the
    # browser checks: CORS). Both still need a signed link.
    def allow_browser_access!(origin)
      rule = { allowed_origins: [ origin ], allowed_methods: %w[GET PUT], allowed_headers: %w[*], max_age_seconds: 1.hour.to_i }
      guard { @client.put_bucket_cors(bucket:, cors_configuration: { cors_rules: [ rule ] }) }
    end

    def url_for(key, expires_in: Rails.configuration.x.video_storage.url_expiry)
      Aws::S3::Presigner.new(client: @client).presigned_url(:get_object, bucket:, key:, expires_in: expires_in.to_i)
    end

    # url_for, for the hundreds of pieces in an HLS list. Signs them itself:
    # the Presigner prepares a whole request for each, about 4 times slower.
    def urls_for(keys, expires_in:)
      signer = Aws::Sigv4::Signer.new(service: "s3", region: @client.config.region,
                                      credentials_provider: @client.config.credentials, uri_escape_path: false)
      base = Aws::S3::Bucket.new(bucket, client: @client).url
      keys.map do |key|
        signer.presign_url(http_method: "GET", url: "#{base}/#{Seahorse::Util.uri_path_escape(key)}",
                           body_digest: "UNSIGNED-PAYLOAD", expires_in: expires_in.to_i).to_s
      end
    end

    private

    def guard
      yield
    rescue Aws::Errors::ServiceError, Seahorse::Client::NetworkingError, SystemCallError, IOError => e
      raise StorageUnavailable, "#{e.class}: #{e.message}"
    end
  end
end
