# frozen_string_literal: true

require "open3"
require "fileutils"

# Generates small test videos with ffmpeg on first use and caches them under
# tmp/test_clips, so the repo carries no binary fixtures.
module VideoClips
  SECONDS = 3
  SHORT_SECONDS = 1
  LONG_SECONDS = 30
  # NTSC-family rate that phones and cameras record at; frame times never land on whole seconds.
  NTSC_RATE = "30000/1001"
  # Audio that outlasts the video: a few frames' worth (AAC routinely does this) and a lot (screen recorders).
  OVERHANG_VIDEO_SECONDS = 12
  OVERHANG_AUDIO_SECONDS = 12.05
  # 360 frames at 29.97 fps = 12.012 s: a tail of a few ms past a 6 s segment boundary with no frame in it.
  NTSC_TAIL_FRAMES = 360
  LONG_AUDIO_VIDEO_SECONDS = 10
  LONG_AUDIO_AUDIO_SECONDS = 13
  DIR = Rails.root.join("tmp/test_clips")

  # Display sizes (after rotation), used by specs instead of literal numbers.
  SIZES = {
    hd: { width: 1920, height: 1080 },
    long: { width: 1920, height: 1080 },
    no_audio: { width: 1280, height: 720 },
    small_odd: { width: 853, height: 479 },
    portrait: { width: 1080, height: 1920 },
    short: { width: 640, height: 360 },
    webm_streamed: { width: 640, height: 360 },
    ntsc: { width: 1280, height: 720 },
    ntsc_tail: { width: 640, height: 360 },
    audio_overhang: { width: 640, height: 360 },
    long_audio: { width: 640, height: 360 }
  }.freeze

  FILES = {
    hd: "hd.mp4", long: "long.mp4", no_audio: "no_audio.mp4", small_odd: "small_odd.mp4",
    portrait: "portrait.mp4", short: "short.mp4", webm_streamed: "streamed.webm",
    audio_only: "audio_only.m4a", not_video: "not_video.mp4",
    ntsc: "ntsc.mp4", ntsc_tail: "ntsc_tail.mp4", audio_overhang: "audio_overhang.mp4", long_audio: "long_audio.mp4"
  }.freeze

  def self.path(name)
    target = DIR.join(FILES.fetch(name))
    generate(name, target) unless target.exist?
    target
  end

  def self.generate(name, target)
    FileUtils.mkdir_p(DIR)
    return File.write(target, "this is not a video\n") if name == :not_video
    return run("-f", "lavfi", "-i", "sine=frequency=440:duration=#{SHORT_SECONDS}", "-c:a", "aac", target.to_s) if name == :audio_only
    # -display_rotation (an input option) tags the copy with a 90° display
    # matrix, the way phones record portrait video.
    return run("-display_rotation:v:0", "90", "-i", path(:hd).to_s, "-c", "copy", target.to_s) if name == :portrait
    return streamed_webm(target) if name == :webm_streamed
    return uneven_audio(target, name) if %i[audio_overhang long_audio].include?(name)

    if name == :ntsc
      size = SIZES.fetch(:ntsc)
      return run("-f", "lavfi", "-i", "testsrc=size=#{size[:width]}x#{size[:height]}:rate=#{NTSC_RATE}:duration=#{LONG_SECONDS}",
                 "-f", "lavfi", "-i", "sine=frequency=440:duration=#{LONG_SECONDS}",
                 "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", "-c:a", "aac", "-shortest", target.to_s)
    end

    if name == :ntsc_tail
      size = SIZES.fetch(:ntsc_tail)
      return run("-f", "lavfi", "-i", "testsrc=size=#{size[:width]}x#{size[:height]}:rate=#{NTSC_RATE}",
                 "-frames:v", NTSC_TAIL_FRAMES.to_s, "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", target.to_s)
    end

    size = SIZES.fetch(name)
    seconds = { short: SHORT_SECONDS, long: LONG_SECONDS }.fetch(name, SECONDS)
    video = [ "-f", "lavfi", "-i", "testsrc=size=#{size[:width]}x#{size[:height]}:rate=30:duration=#{seconds}" ]
    tone = [ "-f", "lavfi", "-i", "sine=frequency=440:duration=#{seconds}" ]
    # yuv420p can't hold odd dimensions, so the odd clip is yuv444p.
    encode = [ "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", name == :small_odd ? "yuv444p" : "yuv420p" ]

    case name
    when :hd
      run(*video, *tone, "-filter_complex", "[1:a]pan=5.1|c0=c0|c1=c0|c2=c0|c3=c0|c4=c0|c5=c0[a]",
          "-map", "0:v", "-map", "[a]", *encode, "-c:a", "aac", "-shortest", target.to_s)
    when :no_audio
      run(*video, *encode, target.to_s)
    else
      run(*video, *tone, *encode, "-c:a", "aac", "-shortest", target.to_s)
    end
  end

  # Video and audio of different lengths (no -shortest), so the container
  # duration is the audio's, not the video's.
  def self.uneven_audio(target, name)
    size = SIZES.fetch(name)
    video_seconds, audio_seconds = name == :audio_overhang ?
      [ OVERHANG_VIDEO_SECONDS, OVERHANG_AUDIO_SECONDS ] : [ LONG_AUDIO_VIDEO_SECONDS, LONG_AUDIO_AUDIO_SECONDS ]
    run("-f", "lavfi", "-i", "testsrc=size=#{size[:width]}x#{size[:height]}:rate=30:duration=#{video_seconds}",
        "-f", "lavfi", "-i", "sine=frequency=440:duration=#{audio_seconds}",
        "-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", "yuv420p", "-c:a", "aac", target.to_s)
  end

  # Browsers' MediaRecorder writes WebM as a stream: no seek index and no
  # duration. Writing to a pipe reproduces that.
  def self.streamed_webm(target)
    size = SIZES.fetch(:webm_streamed)
    out, err, status = Open3.capture3(
      "ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error",
      "-f", "lavfi", "-i", "testsrc=size=#{size[:width]}x#{size[:height]}:rate=30:duration=#{SECONDS}",
      "-f", "lavfi", "-i", "sine=duration=#{SECONDS}",
      "-c:v", "libvpx-vp9", "-deadline", "realtime", "-cpu-used", "8", "-c:a", "libopus", "-shortest",
      "-f", "webm", "pipe:1", binmode: true
    )
    raise "ffmpeg failed generating a streamed webm: #{err}" unless status.success?

    File.binwrite(target, out)
  end

  def self.run(*args)
    _out, err, status = Open3.capture3("ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error", "-y", *args)
    raise "ffmpeg failed generating a test clip: #{err}" unless status.success?
  end
end
