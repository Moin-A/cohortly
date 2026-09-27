# frozen_string_literal: true

require "open3"

module Video
  # Picks the fastest H.264 encoder that actually works on this machine.
  # Hardware encoders can be compiled into ffmpeg without the hardware being
  # present, so each candidate encodes one tiny frame. Cached per process.
  # ENV["VIDEO_ENCODER"] skips detection.
  class EncoderSelector
    PREFERENCE = %w[h264_videotoolbox h264_nvenc libx264].freeze

    def self.call
      @encoder ||= new.call
    end

    def self.reset!
      @encoder = nil
    end

    def initialize(override: ENV["VIDEO_ENCODER"])
      @override = override
    end

    def call
      return @override if @override.present?

      PREFERENCE.find { |encoder| usable?(encoder) } || PREFERENCE.last
    end

    def usable?(encoder)
      _out, status = Open3.capture2e(
        "ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error",
        "-f", "lavfi", "-i", "color=size=256x256:duration=0.1",
        "-frames:v", "1", "-c:v", encoder, "-f", "null", "-"
      )
      status.success?
    end
  end
end
