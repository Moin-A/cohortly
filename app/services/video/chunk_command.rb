# frozen_string_literal: true

module Video
  # ffmpeg arguments for one video slice. ffmpeg reads only this slice's time
  # range from the source URL (HTTP range requests), encodes every rendition,
  # and writes HLS segments whose timestamps and numbers continue from the
  # previous slice, so the slices join into one seamless stream.
  module ChunkCommand
    HWACCEL = { "h264_videotoolbox" => "videotoolbox", "h264_nvenc" => "cuda" }.freeze
    # Input is read a little past the slice; the trim filter makes the exact cut.
    READ_MARGIN_SECONDS = 1

    module_function

    def build(input:, output_dir:, start:, duration:, encoder:, probe:, threads: nil)
      renditions = Renditions.for_probe(probe)
      [
        "ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error", "-y",
        *(HWACCEL.key?(encoder) ? [ "-hwaccel", HWACCEL.fetch(encoder) ] : []),
        "-ss", seconds(start), "-t", seconds(duration + READ_MARGIN_SECONDS),
        "-i", input.to_s,
        "-an",
        "-filter_complex", filter_graph(renditions, probe, duration),
        *renditions.each_index.flat_map { |i| [ "-map", "[v#{i}]" ] },
        "-c:v", encoder,
        *(encoder == "libx264" ? [ "-preset", "veryfast" ] : []),
        *(threads ? [ "-threads", threads.to_s ] : []),
        *renditions.each_with_index.flat_map { |r, i| [ "-b:v:#{i}", r.bitrate ] },
        "-pix_fmt", "yuv420p",
        # Keep source frame timing: the default (cfr) pads -t with duplicate
        # frames, one per slice boundary at 29.97 fps.
        "-fps_mode", "passthrough",
        # ...and the source's time base. The default (1/frame rate) rounds a
        # jittery browser timestamp like 59.999 up to 60.0, which starts an
        # extra segment at the slice boundary.
        "-enc_time_base:v", "demux",
        "-force_key_frames", "expr:gte(t,n_forced*#{SEGMENT_SECONDS})",
        "-output_ts_offset", seconds(start),
        "-f", "hls", "-hls_time", SEGMENT_SECONDS.to_s, "-hls_playlist_type", "vod",
        "-start_number", (start / SEGMENT_SECONDS).round.to_s,
        "-hls_segment_filename", File.join(output_dir.to_s, "stream_%v", SEGMENT_PATTERN),
        "-var_stream_map", renditions.each_with_index.map { |r, i| "v:#{i},name:#{r.name}" }.join(" "),
        File.join(output_dir.to_s, "stream_%v", "index.m3u8")
      ]
    end

    # trim keeps frames with (seek-relative) timestamps in [0, duration): the
    # next slice starts exactly where this one ends, with no frame in both.
    def filter_graph(renditions, probe, duration)
      split = "[0:v]trim=end=#{seconds(duration)},split=#{renditions.size}" + renditions.each_index.map { |i| "[s#{i}]" }.join
      scales = renditions.each_with_index.map { |r, i| "[s#{i}]scale=#{Renditions.scale(r, probe)}[v#{i}]" }
      ([ split ] + scales).join(";")
    end

    # 120 → "120", 20.5 → "20.5"
    def seconds(value)
      rounded = value.to_f.round(3)
      rounded == rounded.to_i ? rounded.to_i.to_s : rounded.to_s
    end
  end
end
