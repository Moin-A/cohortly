# frozen_string_literal: true

module Video
  # Rewrites a container without re-encoding (-c copy) into MKV, which gets a
  # seek index and a duration. Browser-recorded WebM has neither, and slices
  # need both for range reads.
  module Remuxer
    MEZZANINE_NAME = "mezzanine.mkv"
    CONTENT_TYPE = "video/x-matroska"
    TIMEOUT = 30.minutes

    module_function

    def call(source, output_path)
      Runner.run!(
        [ "ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error", "-y",
         "-i", source.to_s,
         "-map", "0:v:0", "-map", "0:a:0?", "-c", "copy",
         "-f", "matroska", output_path.to_s ],
        timeout: TIMEOUT
      )
    end
  end
end
