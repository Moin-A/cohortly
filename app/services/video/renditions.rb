# frozen_string_literal: true

module Video
  # The output ladder. Chosen by the source's short side, so portrait video
  # keeps its resolution and nothing is ever upscaled.
  module Renditions
    Rendition = Data.define(:short_side, :bitrate) do
      def name = "#{short_side}p"
      def bitrate_bps = bitrate.delete_suffix("k").to_i * 1000
    end

    LADDER = [
      Rendition.new(short_side: 1080, bitrate: "5000k"),
      Rendition.new(short_side: 720, bitrate: "2800k")
    ].freeze

    AUDIO_BITRATE = "128k"
    AUDIO_BITRATE_BPS = 128_000
    AUDIO_CODEC = "mp4a.40.2"

    module_function

    def for_probe(probe)
      short = [ probe.width, probe.height ].min
      fitting = LADDER.select { |r| r.short_side <= short }
      return fitting if fitting.any?

      # Below the ladder: keep the source size, even for yuv420p.
      [ Rendition.new(short_side: short - short % 2, bitrate: LADDER.last.bitrate) ]
    end

    def scale(rendition, probe)
      probe.landscape? ? "-2:#{rendition.short_side}" : "#{rendition.short_side}:-2"
    end

    # Mirrors ffmpeg's "-2": keep the aspect ratio, round to the nearest even number.
    def resolution(rendition, probe)
      short, long = [ probe.width, probe.height ].minmax
      scaled_long = ((long * rendition.short_side / short.to_f) / 2).round * 2
      probe.landscape? ? "#{scaled_long}x#{rendition.short_side}" : "#{rendition.short_side}x#{scaled_long}"
    end

    # H.264 High profile; level 4.0 for 1080p, 3.1 below.
    def codecs(rendition)
      rendition.short_side >= 1080 ? "avc1.640028" : "avc1.64001f"
    end
  end
end
