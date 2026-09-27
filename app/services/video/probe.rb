# frozen_string_literal: true

require "open3"
require "json"

module Video
  # Runs ffprobe on a local file or URL. Width/height are the *display* size:
  # phones store portrait video as landscape frames plus a rotation tag, and
  # ffmpeg auto-rotates on decode.
  class Probe
    # ffprobe names MP4/MOV "mov,mp4,m4a,3gp,3g2,mj2". These carry a
    # time→byte index that HTTP range reads can use directly.
    MOV_FAMILY = "mov"
    # Format name for a Result rebuilt from stored columns (already planned).
    PLANNED_FORMAT = "planned"

    Result = Data.define(:duration, :width, :height, :audio, :format_name) do
      def audio? = audio
      def landscape? = width >= height

      # Other containers (WebM/MKV, often without an index or duration when a
      # browser recorded them) are remuxed to MKV before slicing.
      def remux_needed?
        format_name != PLANNED_FORMAT && !format_name.to_s.split(",").include?(MOV_FAMILY)
      end
    end

    def self.call(source, require_duration: true) = new.call(source, require_duration:)

    def call(source, require_duration:)
      out, err, status = Open3.capture3(
        "ffprobe", "-v", "error", "-print_format", "json", "-show_format", "-show_streams", source.to_s
      )
      raise InvalidInput, "ffprobe could not read the file: #{err.strip}" unless status.success?

      data = JSON.parse(out)
      streams = data.fetch("streams", [])
      # attached_pic is cover art (e.g. an MP3's album image), not real video.
      video = streams.find { |s| s["codec_type"] == "video" && s.dig("disposition", "attached_pic") != 1 }
      raise InvalidInput, "no video stream" if video.nil?

      duration = data.dig("format", "duration").to_f
      raise InvalidInput, "no playable duration" if require_duration && !duration.positive?

      width, height = display_size(video)
      Result.new(duration:, width:, height:,
                 audio: streams.any? { |s| s["codec_type"] == "audio" },
                 format_name: data.dig("format", "format_name").to_s)
    rescue JSON::ParserError
      raise InvalidInput, "ffprobe returned unreadable output"
    end

    private

    def display_size(stream)
      rotation = Array(stream["side_data_list"]).filter_map { |d| d["rotation"] }.first.to_i
      width, height = stream.fetch("width"), stream.fetch("height")
      rotation.abs % 180 == 90 ? [ height, width ] : [ width, height ]
    end
  end
end
