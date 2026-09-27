# frozen_string_literal: true

require "open3"
require "fileutils"

# Generates small test videos with ffmpeg on first use and caches them under
# tmp/test_clips, so the repo carries no binary fixtures.
module VideoClips
  SECONDS = 3
  SHORT_SECONDS = 1
  LONG_SECONDS = 30
  DIR = Rails.root.join("tmp/test_clips")

  # Display sizes (after rotation), used by specs instead of literal numbers.
  SIZES = {
    hd: { width: 1920, height: 1080 },
    long: { width: 1920, height: 1080 },
    no_audio: { width: 1280, height: 720 },
    small_odd: { width: 853, height: 479 },
    portrait: { width: 1080, height: 1920 },
    short: { width: 640, height: 360 },
    webm_streamed: { width: 640, height: 360 }
  }.freeze

  FILES = {
    hd: "hd.mp4", long: "long.mp4", no_audio: "no_audio.mp4", small_odd: "small_odd.mp4",
    portrait: "portrait.mp4", short: "short.mp4", webm_streamed: "streamed.webm",
    audio_only: "audio_only.m4a", not_video: "not_video.mp4"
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
