# frozen_string_literal: true

module Video
  # ffmpeg arguments for the whole audio track, encoded once. Encoding AAC per
  # slice would put clicks and gaps at every slice boundary.
  module AudioCommand
    module_function

    def build(input:, output_dir:)
      dir = File.join(output_dir.to_s, "audio")
      [
        "ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error", "-y",
        "-i", input.to_s,
        "-vn", "-c:a", "aac", "-ac", "2", "-b:a", Renditions::AUDIO_BITRATE,
        "-f", "hls", "-hls_time", SEGMENT_SECONDS.to_s, "-hls_playlist_type", "vod",
        "-start_number", "0",
        "-hls_segment_filename", File.join(dir, SEGMENT_PATTERN),
        File.join(dir, "index.m3u8")
      ]
    end

    # The whole audio as raw 16 kHz mono 16-bit PCM, the input Transcriber expects.
    def pcm(input:, output:)
      [
        "ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error", "-y",
        "-i", input.to_s,
        "-vn", "-ac", "1", "-ar", Transcriber::SAMPLE_RATE.to_s, "-f", "s16le", output.to_s
      ]
    end
  end
end
