# frozen_string_literal: true

# Settings for video storage and chunked transcoding (Phase 5).
Rails.application.configure do
  # Dev/test: RustFS from docker-compose.yml. Production: AWS S3 with the
  # instance's IAM role, so no endpoint or keys are set there.
  endpoint = ENV.fetch("S3_ENDPOINT") { Rails.env.production? ? nil : "http://localhost:9000" }

  config.x.video_storage.bucket = ENV.fetch("VIDEO_BUCKET", "cohortly-#{Rails.env}")
  # INTELLIGENT_TIERING in production; RustFS rejects it, so unset locally.
  config.x.video_storage.hls_storage_class = ENV["HLS_STORAGE_CLASS"].presence
  config.x.video_storage.url_expiry = 6.hours
  config.x.video_storage.client_options = {
    region: ENV.fetch("AWS_REGION", "us-east-1"),
    endpoint:,
    force_path_style: endpoint.present?,
    access_key_id: ENV["S3_ACCESS_KEY"],
    secret_access_key: ENV["S3_SECRET_KEY"],
    # S3-compatible servers may reject the SDK's newer default checksums.
    request_checksum_calculation: "when_required",
    response_checksum_validation: "when_required"
  }.compact

  # Slice length must be a multiple of Video::SEGMENT_SECONDS (6).
  config.x.transcode.slice_seconds = Integer(ENV.fetch("TRANSCODE_SLICE_SECONDS", 60))
  # ffmpeg threads per slice; nil lets ffmpeg decide. Tuned by benchmark (5c).
  config.x.transcode.ffmpeg_threads = ENV["TRANSCODE_FFMPEG_THREADS"]&.then { Integer(_1) }
end
