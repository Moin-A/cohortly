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

    # duration is the video stream's length (what slices cover and playback
    # lasts); audio_duration is the audio stream's, which often differs.
    Result = Data.define(:duration, :width, :height, :audio, :format_name, :audio_duration) do
      def initialize(audio_duration: nil, **rest) = super(audio_duration:, **rest)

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

      container = data.dig("format", "duration").to_f
      duration = stream_duration(video) || container
      raise InvalidInput, "no playable duration" if require_duration && !duration.positive?

      audio = streams.find { |s| s["codec_type"] == "audio" }
      width, height = display_size(video)
      Result.new(duration:, width:, height:, audio: !audio.nil?,
                 audio_duration: audio && (stream_duration(audio) || container),
                 format_name: data.dig("format", "format_name").to_s)
    rescue JSON::ParserError
      raise InvalidInput, "ffprobe returned unreadable output"
    end

    private

    # MP4 streams carry "duration"; Matroska only has a DURATION tag
    # ("00:00:10.000000000"). nil when neither is there.
    def stream_duration(stream)
      seconds = stream["duration"].to_f
      return seconds if seconds.positive?

      tag = stream.dig("tags", "DURATION") or return nil
      hours, minutes, secs = tag.split(":")
      total = hours.to_i * 3600 + minutes.to_i * 60 + secs.to_f
      total.positive? ? total : nil
    end

    def display_size(stream)
      rotation = Array(stream["side_data_list"]).filter_map { |d| d["rotation"] }.first.to_i
      width, height = stream.fetch("width"), stream.fetch("height")
      rotation.abs % 180 == 90 ? [ height, width ] : [ width, height ]
    end
  end
end
