# frozen_string_literal: true

require "open3"

module Video
  # One JPEG frame for the poster. 10% in usually skips black intro frames; if
  # that position yields nothing, the first frame is used.
  module PosterExtractor
    POSITION = 0.1
    TIMEOUT = 2.minutes

    module_function

    def call(source, duration:)
      frame_at(source, duration * POSITION).presence ||
        frame_at(source, 0).presence ||
        raise(TranscodeError, "could not extract a poster frame")
    end

    def frame_at(source, seconds)
      Runner.run!(
        [ "ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error",
         "-ss", seconds.to_s, "-i", source.to_s,
         "-frames:v", "1", "-q:v", "2", "-f", "image2", "-c:v", "mjpeg", "-" ],
        timeout: TIMEOUT
      ).b
    rescue TranscodeError
      ""
    end
  end
end
