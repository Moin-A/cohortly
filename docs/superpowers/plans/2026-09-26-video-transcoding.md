# Video Transcoding to HLS Implementation Plan

> **Superseded.** Replaced by the chunked design in `docs/superpowers/specs/2026-09-26-chunked-transcoding-design.md`. Do not implement this plan.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Video uploads are transcoded in a Solid Queue job with ffmpeg into adaptive HLS (1080p + 720p), published to S3-compatible storage, and played in the browser with hls.js.

**Architecture:** Small single-purpose units under `app/services/video/` (Probe → EncoderSelector → HlsCommand → Transcoder, plus PosterExtractor and HlsPublisher) are orchestrated by `TranscodeVideoJob` on a dedicated `transcode` queue (one ffmpeg per worker thread). `MediaFile` gains a status lifecycle (processing/ready/failed) and enqueues the job after a video upload commits. `RequeueStuckTranscodesJob` recovers transcodes lost to worker crashes. Development storage is RustFS (an S3-compatible server) in Docker.

**Tech Stack:** Rails 8.1, Ruby 3.4, SQLite, Solid Queue, Active Storage (Disk in test, S3 service in dev/prod), aws-sdk-s3, ffmpeg/ffprobe (9.x locally), RSpec + ViewComponent test helpers, Stimulus + importmap, hls.js.

**Spec:** `docs/superpowers/specs/2026-09-26-video-transcoding-design.md`

## Global Constraints

- Output: H.264 renditions at short side 1080 (5000k) and 720 (2800k); AAC stereo 128k (`-ac 2`); HLS VOD, 6-second segments; `-pix_fmt yuv420p`.
- Never upscale. Renditions are chosen by the source's **short side** (so a portrait 1080×1920 video gets 1080p and 720p). A source below 720 gets one rendition at its own short side rounded down to even.
- Encoder preference: `h264_videotoolbox`, `h264_nvenc`, then `libx264`; `ENV["VIDEO_ENCODER"]` overrides. Hardware decode (`-hwaccel videotoolbox` / `-hwaccel cuda`) only with the matching encoder.
- ffmpeg/ffprobe are always run with argument arrays (`Open3`), never a shell string.
- Storage keys: `media/<id>/hls/attempt-<n>/master.m3u8`, `…/stream_<name>/index.m3u8`, `…/stream_<name>/seg_000.ts`. Only `media/*/hls/*` is publicly readable.
- Failures: `retry_on Video::TranscodeError, Video::StorageUnavailable, attempts: 3, wait: :polynomially_longer`; `discard_on Video::InvalidInput`; both end with `status: "failed"` and `failure_reason`.
- Sweeper: every 15 minutes; stuck = `processing`, started (`transcode_attempts > 0`), and not updated for 4 × duration + 30 min (2 h if duration unknown); cap 5 attempts.
- Size caps: image 40 MB (unchanged), video **2 GB**, audio 99 MB.
- **SQLite:** the Solid Queue database is SQLite, so all workers must run on the same machine as the app. Workers on several machines need PostgreSQL/MySQL; that is out of scope for this phase.
- Tests: no magic numbers. Define limits, sizes and thresholds as constants and reference them in specs (e.g. `MediaFile::VIDEO_SIZE_LIMIT`, `Video::HlsCommand::SEGMENT_SECONDS`).
- Match the existing code style: explanatory comments like `app/models/media_file.rb`, one class per file, `# frozen_string_literal: true` where neighbouring files use it.
- Never commit `.env` and never print its values.
- Commit subjects follow the repo style (`Add … (phase 5)`). Every commit message ends with these trailer lines:
  ```
  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01RYGWbWrjf3cSUyhTtfQ2FE
  ```
  The commit commands below show only the subject; add the trailer, e.g. `git commit -m "<subject>" -m "Co-Authored-By: …" -m "Claude-Session: …"`.

## Review Focus

1. **Rotated portrait phone video** (display-matrix rotation 90°): it must play upright at 1080×1920 / 720×1280, not sideways and not upscaled to 1920 wide. Pinned in Task 1 (Probe swaps dimensions), Task 3 (portrait scale uses width) and Task 4 (a real transcode yields 1080×1920).
2. **Video with no audio track**: the transcode must succeed without audio maps rather than fail on `0:a:0`. Pinned in Task 3 and Task 4.
3. **Sub-720 or odd-sized source (e.g. 853×479)**: one rendition at 478p with even dimensions; no upscaling and no encoder error on odd sizes. Pinned in Task 3 and Task 4.
4. **Spoofed or non-video file** (a text file uploaded as `video/mp4`, an audio-only file, or a still image): the video is marked failed immediately with a reason and is not retried. Pinned in Task 1 (Probe raises `InvalidInput`) and Task 9 (the job discards, 1 attempt).
5. **Very short clip (1 s)**: the poster still extracts (10% = 0.1 s) and at least one segment is produced. Pinned in Task 4 and Task 5.

---

## File Structure

| File | Responsibility |
|---|---|
| `app/services/video.rb` | `Video` namespace + error classes (`Error`, `InvalidInput`, `TranscodeError`, `StorageUnavailable`) |
| `app/services/video/probe.rb` | ffprobe → `Probe::Result` (display width/height, duration, audio?) |
| `app/services/video/encoder_selector.rb` | picks a working H.264 encoder once per process |
| `app/services/video/hls_command.rb` | pure: builds the ffmpeg argument array |
| `app/services/video/transcoder.rb` | runs the command with timeout and error capture |
| `app/services/video/poster_extractor.rb` | one JPEG frame at 10% of duration |
| `app/services/video/hls_publisher.rb` | storage check, upload with content types (playlists last), prefix delete |
| `app/jobs/transcode_video_job.rb` | orchestrates one attempt |
| `app/jobs/requeue_stuck_transcodes_job.rb` | recurring recovery of crashed transcodes |
| `app/models/media_file.rb` | status lifecycle, poster, size caps, enqueue hook, key helpers |
| `app/views/media_files/_media.html.erb` | renders image / processing / ready player / failed |
| `app/javascript/controllers/hls_player_controller.js` | hls.js wiring |
| `lib/tasks/dev_storage.rake` | creates the dev bucket, public-read policy for HLS, CORS |
| `docker-compose.yml` | RustFS for development |
| `spec/support/video_clips.rb` | generates test clips with ffmpeg, cached in `tmp/test_clips` |

---

### Task 1: Video namespace, errors, test clips, and `Video::Probe`

**Files:**
- Create: `app/services/video.rb`
- Create: `app/services/video/probe.rb`
- Create: `spec/support/video_clips.rb`
- Modify: `spec/rails_helper.rb` (uncomment the support loader)
- Test: `spec/services/video/probe_spec.rb`

**Interfaces:**
- Produces: `Video::Error < StandardError`; `Video::InvalidInput`, `Video::TranscodeError`, `Video::StorageUnavailable` (all `< Video::Error`).
- Produces: `Video::Probe.call(path) → Video::Probe::Result` with `#duration` (Float seconds), `#width`, `#height` (Integers, **display** orientation), `#audio?`, `#landscape?`. Raises `Video::InvalidInput`.
- Produces: `VideoClips.path(name) → Pathname` for `:hd` (1920×1080, 5.1 audio), `:no_audio` (1280×720), `:small_odd` (853×479, stereo), `:portrait` (`:hd` with 90° display rotation), `:short` (640×360, `VideoClips::SHORT_SECONDS`), `:audio_only`, `:not_video`. `VideoClips::SECONDS`, `VideoClips::SHORT_SECONDS`, `VideoClips::SIZES[name] → { width:, height: }` (display size).

- [ ] **Step 1: Enable spec/support loading**

In `spec/rails_helper.rb`, uncomment this line (currently commented out):

```ruby
Rails.root.glob('spec/support/**/*.rb').sort_by(&:to_s).each { |f| require f }
```

- [ ] **Step 2: Write the clip helper**

`spec/support/video_clips.rb`:

```ruby
# frozen_string_literal: true

require "open3"
require "fileutils"

# Generates small test videos with ffmpeg on first use and caches them under
# tmp/test_clips, so the repo carries no binary fixtures. Every clip is a
# testsrc pattern plus (optionally) a sine tone.
module VideoClips
  SECONDS = 3
  SHORT_SECONDS = 1
  DIR = Rails.root.join("tmp/test_clips")

  # Display sizes (after rotation), used by specs instead of literal numbers.
  SIZES = {
    hd: { width: 1920, height: 1080 },
    no_audio: { width: 1280, height: 720 },
    small_odd: { width: 853, height: 479 },
    portrait: { width: 1080, height: 1920 },
    short: { width: 640, height: 360 }
  }.freeze

  FILES = {
    hd: "hd.mp4", no_audio: "no_audio.mp4", small_odd: "small_odd.mp4",
    portrait: "portrait.mp4", short: "short.mp4", audio_only: "audio_only.m4a",
    not_video: "not_video.mp4"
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

    # -display_rotation is an input option: it tags the copy with a 90° display
    # matrix, the way phones record portrait video.
    return run("-display_rotation:v:0", "90", "-i", path(:hd).to_s, "-c", "copy", target.to_s) if name == :portrait

    size = SIZES.fetch(name)
    seconds = name == :short ? SHORT_SECONDS : SECONDS
    video = ["-f", "lavfi", "-i", "testsrc=size=#{size[:width]}x#{size[:height]}:rate=30:duration=#{seconds}"]
    tone = ["-f", "lavfi", "-i", "sine=frequency=440:duration=#{seconds}"]
    # yuv420p can't hold odd dimensions, so the odd clip is yuv444p.
    pix_fmt = name == :small_odd ? "yuv444p" : "yuv420p"
    encode = ["-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", pix_fmt]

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

  def self.run(*args)
    _out, err, status = Open3.capture3("ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error", "-y", *args)
    raise "ffmpeg failed generating a test clip: #{err}" unless status.success?
  end
end
```

- [ ] **Step 3: Write the failing Probe spec**

`spec/services/video/probe_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::Probe do
  it "reads duration, size and audio presence" do
    result = described_class.call(VideoClips.path(:hd))

    expect(result.duration).to be_within(0.1).of(VideoClips::SECONDS)
    expect(result.width).to eq(VideoClips::SIZES[:hd][:width])
    expect(result.height).to eq(VideoClips::SIZES[:hd][:height])
    expect(result).to be_audio
    expect(result).to be_landscape
  end

  it "reports display size for a rotated (portrait) video" do
    result = described_class.call(VideoClips.path(:portrait))

    expect(result.width).to eq(VideoClips::SIZES[:portrait][:width])
    expect(result.height).to eq(VideoClips::SIZES[:portrait][:height])
    expect(result).not_to be_landscape
  end

  it "reports no audio when the file has none" do
    expect(described_class.call(VideoClips.path(:no_audio))).not_to be_audio
  end

  it "raises InvalidInput for a file ffprobe can't read" do
    expect { described_class.call(VideoClips.path(:not_video)) }.to raise_error(Video::InvalidInput)
  end

  it "raises InvalidInput for a file with no video stream" do
    expect { described_class.call(VideoClips.path(:audio_only)) }.to raise_error(Video::InvalidInput, /no video/)
  end

  it "raises InvalidInput for a missing file" do
    expect { described_class.call(Rails.root.join("tmp/does-not-exist.mp4")) }.to raise_error(Video::InvalidInput)
  end

  it "raises InvalidInput for a still image (no duration)" do
    png = Rails.root.join("tmp/test_clips/still.png")
    Vips::Image.black(8, 8).pngsave(png.to_s)

    expect { described_class.call(png) }.to raise_error(Video::InvalidInput)
  end
end
```

Add `require "vips"` at the top of the spec (after `rails_helper`) for the last example.

- [ ] **Step 4: Run it to verify it fails**

Run: `bundle exec rspec spec/services/video/probe_spec.rb`
Expected: FAIL with `NameError: uninitialized constant Video`

- [ ] **Step 5: Implement the namespace and errors**

`app/services/video.rb`:

```ruby
# frozen_string_literal: true

# Video transcoding units (Phase 5). The error classes live here so jobs can
# rescue them by category:
#   InvalidInput       – the file is not a usable video; retrying won't help
#   TranscodeError     – ffmpeg failed or timed out; worth retrying
#   StorageUnavailable – the bucket couldn't be reached; worth retrying
module Video
  class Error < StandardError; end
  class InvalidInput < Error; end
  class TranscodeError < Error; end
  class StorageUnavailable < Error; end
end
```

- [ ] **Step 6: Implement Probe**

`app/services/video/probe.rb`:

```ruby
# frozen_string_literal: true

require "open3"
require "json"

module Video
  # Runs ffprobe on a local file and returns what the rest of the pipeline
  # needs. Width/height are the *display* size: phones store portrait video as
  # landscape frames plus a 90° rotation tag, and ffmpeg auto-rotates on decode.
  class Probe
    Result = Data.define(:duration, :width, :height, :audio) do
      def audio? = audio
      def landscape? = width >= height
    end

    def self.call(path) = new.call(path)

    def call(path)
      out, err, status = Open3.capture3(
        "ffprobe", "-v", "error", "-print_format", "json", "-show_format", "-show_streams", path.to_s
      )
      raise InvalidInput, "ffprobe could not read the file: #{err.strip}" unless status.success?

      data = JSON.parse(out)
      streams = data.fetch("streams", [])
      # attached_pic is cover art (e.g. an MP3's album image), not real video.
      video = streams.find { |s| s["codec_type"] == "video" && s.dig("disposition", "attached_pic") != 1 }
      raise InvalidInput, "no video stream" if video.nil?

      duration = data.dig("format", "duration").to_f
      raise InvalidInput, "no playable duration" unless duration.positive?

      width, height = display_size(video)
      Result.new(duration:, width:, height:, audio: streams.any? { |s| s["codec_type"] == "audio" })
    rescue JSON::ParserError
      raise InvalidInput, "ffprobe returned unreadable output"
    end

    private

    def display_size(stream)
      rotation = Array(stream["side_data_list"]).filter_map { |d| d["rotation"] }.first.to_i
      width, height = stream.fetch("width"), stream.fetch("height")
      rotation.abs % 180 == 90 ? [height, width] : [width, height]
    end
  end
end
```

- [ ] **Step 7: Run it to verify it passes**

Run: `bundle exec rspec spec/services/video/probe_spec.rb`
Expected: 7 examples, 0 failures. The first run generates the clips (a few seconds).

- [ ] **Step 8: Run the whole suite**

Run: `bundle exec rspec`
Expected: 0 failures (the support loader must not break existing specs).

- [ ] **Step 9: Commit**

```bash
git add app/services/video.rb app/services/video/probe.rb spec/support/video_clips.rb spec/rails_helper.rb spec/services/video/probe_spec.rb
git commit -m "Add Video::Probe and generated test clips (phase 5)"
```

---

### Task 2: `Video::EncoderSelector`

**Files:**
- Create: `app/services/video/encoder_selector.rb`
- Test: `spec/services/video/encoder_selector_spec.rb`

**Interfaces:**
- Produces: `Video::EncoderSelector.call → String` (memoized per process); `Video::EncoderSelector.reset!`; `Video::EncoderSelector.new(override: ENV["VIDEO_ENCODER"]).call`; `#usable?(encoder) → Boolean`; `Video::EncoderSelector::PREFERENCE`.

An encoder that is compiled into ffmpeg but has no hardware behind it (e.g. `h264_nvenc` on a machine without an NVIDIA GPU) still appears in `ffmpeg -encoders`. So the selector test-encodes one frame with each candidate instead of reading that list. This refines the spec's `-encoders` approach.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::EncoderSelector do
  after { described_class.reset! }

  it "prefers the first usable encoder in PREFERENCE order" do
    selector = described_class.new(override: nil)
    allow(selector).to receive(:usable?) { |encoder| encoder != described_class::PREFERENCE.first }

    expect(selector.call).to eq(described_class::PREFERENCE.second)
  end

  it "picks videotoolbox when everything works" do
    selector = described_class.new(override: nil)
    allow(selector).to receive(:usable?).and_return(true)

    expect(selector.call).to eq("h264_videotoolbox")
  end

  it "falls back to libx264 when nothing tests usable" do
    selector = described_class.new(override: nil)
    allow(selector).to receive(:usable?).and_return(false)

    expect(selector.call).to eq("libx264")
  end

  it "uses the override without testing anything" do
    selector = described_class.new(override: "libx264")
    allow(selector).to receive(:usable?)

    expect(selector.call).to eq("libx264")
    expect(selector).not_to have_received(:usable?)
  end

  it "really test-encodes: libx264 works, a bogus encoder doesn't" do
    selector = described_class.new(override: nil)

    expect(selector.usable?("libx264")).to be(true)
    expect(selector.usable?("not_an_encoder")).to be(false)
  end
end
```

- [ ] **Step 2: Run to verify it fails**

Run: `bundle exec rspec spec/services/video/encoder_selector_spec.rb`
Expected: FAIL with `uninitialized constant Video::EncoderSelector`

- [ ] **Step 3: Implement**

```ruby
# frozen_string_literal: true

require "open3"

module Video
  # Picks the fastest H.264 encoder that actually works on this machine.
  # Hardware encoders can be compiled into ffmpeg without the hardware being
  # present, so each candidate is tried on a single tiny frame. The answer is
  # cached per process. ENV["VIDEO_ENCODER"] skips detection entirely.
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
```

- [ ] **Step 4: Run to verify it passes**

Run: `bundle exec rspec spec/services/video/encoder_selector_spec.rb`
Expected: 5 examples, 0 failures

- [ ] **Step 5: Commit**

```bash
git add app/services/video/encoder_selector.rb spec/services/video/encoder_selector_spec.rb
git commit -m "Add Video::EncoderSelector (phase 5)"
```

---

### Task 3: `Video::HlsCommand`

**Files:**
- Create: `app/services/video/hls_command.rb`
- Test: `spec/services/video/hls_command_spec.rb`

**Interfaces:**
- Consumes: `Video::Probe::Result` (Task 1).
- Produces: `Video::HlsCommand.build(input:, output_dir:, encoder:, probe:) → Array<String>`; `Video::HlsCommand.renditions_for(probe) → Array<Rendition>` with `Rendition#short_side`, `#bitrate`, `#name` (`"1080p"`); constants `RENDITIONS`, `SEGMENT_SECONDS = 6`, `AUDIO_BITRATE = "128k"`, `MASTER_PLAYLIST = "master.m3u8"`, `HWACCEL`.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::HlsCommand do
  def probe(width:, height:, audio: true)
    Video::Probe::Result.new(duration: 10.0, width:, height:, audio:)
  end

  def build(encoder: "libx264", **probe_args)
    described_class.build(input: "/in.mp4", output_dir: "/out", encoder:, probe: probe(**probe_args))
  end

  def value_after(args, flag) = args[args.index(flag) + 1]

  let(:full_hd) { { width: 1920, height: 1080 } }
  let(:rendition_1080) { described_class::RENDITIONS.first }
  let(:rendition_720) { described_class::RENDITIONS.last }

  describe ".renditions_for" do
    it "returns both renditions for a 1080p source" do
      expect(described_class.renditions_for(probe(**full_hd)).map(&:name)).to eq(%w[1080p 720p])
    end

    it "uses the short side, so portrait 1080x1920 also gets both" do
      expect(described_class.renditions_for(probe(width: 1080, height: 1920)).map(&:name)).to eq(%w[1080p 720p])
    end

    it "drops 1080p for a 720p source (no upscaling)" do
      expect(described_class.renditions_for(probe(width: 1280, height: 720)).map(&:name)).to eq(%w[720p])
    end

    it "uses the source's own short side, rounded down to even, below 720" do
      renditions = described_class.renditions_for(probe(width: 853, height: 479))

      expect(renditions.map(&:short_side)).to eq([478])
      expect(renditions.first.bitrate).to eq(rendition_720.bitrate)
    end
  end

  describe ".build" do
    it "starts with ffmpeg and never uses a shell string" do
      args = build(**full_hd)

      expect(args.first).to eq("ffmpeg")
      expect(args).to all(be_a(String))
    end

    it "scales landscape by height and splits into one branch per rendition" do
      graph = value_after(build(**full_hd), "-filter_complex")

      expect(graph).to eq("[0:v]split=2[s0][s1];[s0]scale=-2:1080[v0];[s1]scale=-2:720[v1]")
    end

    it "scales portrait by width" do
      graph = value_after(build(width: 1080, height: 1920), "-filter_complex")

      expect(graph).to eq("[0:v]split=2[s0][s1];[s0]scale=1080:-2[v0];[s1]scale=720:-2[v1]")
    end

    it "sets per-rendition bitrates" do
      args = build(**full_hd)

      expect(value_after(args, "-b:v:0")).to eq(rendition_1080.bitrate)
      expect(value_after(args, "-b:v:1")).to eq(rendition_720.bitrate)
    end

    it "maps audio per rendition and downmixes to stereo" do
      args = build(**full_hd)

      expect(args.each_cons(2).count { |a, b| a == "-map" && b == "0:a:0" }).to eq(2)
      expect(value_after(args, "-ac")).to eq("2")
      expect(value_after(args, "-b:a")).to eq(described_class::AUDIO_BITRATE)
      expect(value_after(args, "-var_stream_map")).to eq("v:0,a:0,name:1080p v:1,a:1,name:720p")
    end

    it "omits all audio arguments when the source has no audio" do
      args = build(**full_hd, audio: false)

      expect(args).not_to include("0:a:0", "-c:a", "-ac")
      expect(value_after(args, "-var_stream_map")).to eq("v:0,name:1080p v:1,name:720p")
    end

    it "writes VOD HLS with fixed-length segments and forced keyframes" do
      args = build(**full_hd)
      seconds = described_class::SEGMENT_SECONDS.to_s

      expect(value_after(args, "-hls_time")).to eq(seconds)
      expect(value_after(args, "-hls_playlist_type")).to eq("vod")
      expect(value_after(args, "-force_key_frames")).to eq("expr:gte(t,n_forced*#{seconds})")
      expect(value_after(args, "-master_pl_name")).to eq(described_class::MASTER_PLAYLIST)
      expect(value_after(args, "-hls_segment_filename")).to eq("/out/stream_%v/seg_%03d.ts")
      expect(args.last).to eq("/out/stream_%v/index.m3u8")
    end

    it "adds matching hardware decoding for hardware encoders only" do
      expect(value_after(build(encoder: "h264_videotoolbox", **full_hd), "-hwaccel")).to eq("videotoolbox")
      expect(value_after(build(encoder: "h264_nvenc", **full_hd), "-hwaccel")).to eq("cuda")
      expect(build(encoder: "libx264", **full_hd)).not_to include("-hwaccel")
    end

    it "puts -hwaccel before -i (it is an input option)" do
      args = build(encoder: "h264_videotoolbox", **full_hd)

      expect(args.index("-hwaccel")).to be < args.index("-i")
    end

    it "uses a fast x264 preset for software encoding" do
      expect(value_after(build(encoder: "libx264", **full_hd), "-preset")).to eq("veryfast")
      expect(build(encoder: "h264_videotoolbox", **full_hd)).not_to include("-preset")
    end
  end
end
```

- [ ] **Step 2: Run to verify it fails**

Run: `bundle exec rspec spec/services/video/hls_command_spec.rb`
Expected: FAIL with `uninitialized constant Video::HlsCommand`

- [ ] **Step 3: Implement**

```ruby
# frozen_string_literal: true

module Video
  # Builds the ffmpeg argument array for one whole-file HLS transcode. Pure:
  # no I/O, so every branch is unit-testable. The shape was verified by hand on
  # landscape, portrait (rotated), no-audio, odd-sized and 1-second clips.
  module HlsCommand
    Rendition = Data.define(:short_side, :bitrate) do
      def name = "#{short_side}p"
    end

    # Largest first. Chosen by the source's short side, so portrait video keeps
    # its full resolution instead of being squeezed into a 1920-wide box.
    RENDITIONS = [
      Rendition.new(short_side: 1080, bitrate: "5000k"),
      Rendition.new(short_side: 720, bitrate: "2800k")
    ].freeze

    SEGMENT_SECONDS = 6
    AUDIO_BITRATE = "128k"
    MASTER_PLAYLIST = "master.m3u8"

    # Hardware decoding only helps when the encoder is on the same hardware.
    HWACCEL = { "h264_videotoolbox" => "videotoolbox", "h264_nvenc" => "cuda" }.freeze

    module_function

    def renditions_for(probe)
      short = [probe.width, probe.height].min
      fitting = RENDITIONS.select { |r| r.short_side <= short }
      return fitting if fitting.any?

      # Below the smallest rendition: keep the source size (even, for yuv420p).
      [Rendition.new(short_side: short - short % 2, bitrate: RENDITIONS.last.bitrate)]
    end

    def build(input:, output_dir:, encoder:, probe:)
      renditions = renditions_for(probe)
      [
        "ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error", "-y",
        *hwaccel_args(encoder),
        "-i", input.to_s,
        "-filter_complex", filter_graph(renditions, probe),
        *map_args(renditions, probe),
        "-c:v", encoder, *encoder_args(encoder),
        *bitrate_args(renditions),
        "-pix_fmt", "yuv420p",
        "-force_key_frames", "expr:gte(t,n_forced*#{SEGMENT_SECONDS})",
        *audio_args(probe),
        "-f", "hls",
        "-hls_time", SEGMENT_SECONDS.to_s,
        "-hls_playlist_type", "vod",
        "-master_pl_name", MASTER_PLAYLIST,
        "-hls_segment_filename", File.join(output_dir.to_s, "stream_%v", "seg_%03d.ts"),
        "-var_stream_map", stream_map(renditions, probe),
        File.join(output_dir.to_s, "stream_%v", "index.m3u8")
      ]
    end

    def hwaccel_args(encoder)
      HWACCEL.key?(encoder) ? ["-hwaccel", HWACCEL.fetch(encoder)] : []
    end

    # [0:v]split=2[s0][s1];[s0]scale=-2:1080[v0];[s1]scale=-2:720[v1]
    def filter_graph(renditions, probe)
      split = "[0:v]split=#{renditions.size}" + renditions.each_index.map { |i| "[s#{i}]" }.join
      scales = renditions.each_with_index.map do |r, i|
        size = probe.landscape? ? "-2:#{r.short_side}" : "#{r.short_side}:-2"
        "[s#{i}]scale=#{size}[v#{i}]"
      end
      ([split] + scales).join(";")
    end

    def map_args(renditions, probe)
      renditions.each_index.flat_map do |i|
        ["-map", "[v#{i}]"] + (probe.audio? ? ["-map", "0:a:0"] : [])
      end
    end

    def encoder_args(encoder)
      encoder == "libx264" ? ["-preset", "veryfast"] : []
    end

    def bitrate_args(renditions)
      renditions.each_with_index.flat_map { |r, i| ["-b:v:#{i}", r.bitrate] }
    end

    # Browsers' MSE rejects 5.1 AAC, so audio is always stereo.
    def audio_args(probe)
      probe.audio? ? ["-c:a", "aac", "-ac", "2", "-b:a", AUDIO_BITRATE] : []
    end

    def stream_map(renditions, probe)
      renditions.each_with_index.map do |r, i|
        ["v:#{i}", (probe.audio? ? "a:#{i}" : nil), "name:#{r.name}"].compact.join(",")
      end.join(" ")
    end
  end
end
```

- [ ] **Step 4: Run to verify it passes**

Run: `bundle exec rspec spec/services/video/hls_command_spec.rb`
Expected: 0 failures

- [ ] **Step 5: Commit**

```bash
git add app/services/video/hls_command.rb spec/services/video/hls_command_spec.rb
git commit -m "Add Video::HlsCommand (phase 5)"
```

---

### Task 4: `Video::Transcoder`

**Files:**
- Create: `app/services/video/transcoder.rb`
- Test: `spec/services/video/transcoder_spec.rb`

**Interfaces:**
- Consumes: `Video::Probe.call`, `Video::EncoderSelector.call`, `Video::HlsCommand.build`.
- Produces: `Video::Transcoder.new(encoder: EncoderSelector.call, timeout: nil).call(input:, output_dir:, probe: Probe.call(input)) → Video::Probe::Result`. Raises `Video::TranscodeError` on a non-zero exit or timeout (message includes the stderr tail). Constants `TIMEOUT_FACTOR = 4`, `TIMEOUT_PADDING = 10.minutes`, `STDERR_TAIL_LINES = 20`.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"
require "open3"

RSpec.describe Video::Transcoder do
  around do |example|
    Dir.mktmpdir("transcoder") { |dir| @out = dir; example.run }
  end

  def transcode(clip, **options)
    described_class.new(**{ encoder: "libx264" }.merge(options)).call(input: VideoClips.path(clip), output_dir: @out)
  end

  def master = File.read(File.join(@out, Video::HlsCommand::MASTER_PLAYLIST))

  def stream_info(path)
    out, _status = Open3.capture2("ffprobe", "-v", "error", "-show_entries", "stream=codec_type,width,height,channels",
                                  "-of", "json", path)
    JSON.parse(out).fetch("streams")
  end

  it "produces a master playlist listing both renditions, with segments" do
    transcode(:hd)

    expect(master).to include("RESOLUTION=1920x1080", "RESOLUTION=1280x720")
    expect(Dir[File.join(@out, "stream_1080p", "seg_*.ts")]).not_to be_empty
    expect(Dir[File.join(@out, "stream_720p", "seg_*.ts")]).not_to be_empty
  end

  it "downmixes 5.1 audio to stereo" do
    transcode(:hd)

    audio = stream_info(File.join(@out, "stream_720p", "seg_000.ts")).find { |s| s["codec_type"] == "audio" }
    expect(audio["channels"]).to eq(2)
  end

  it "returns the probe result" do
    result = transcode(:hd)

    expect(result.duration).to be_within(0.1).of(VideoClips::SECONDS)
  end

  it "keeps a rotated phone video upright at full resolution" do
    transcode(:portrait)
    size = VideoClips::SIZES[:portrait]

    expect(master).to include("RESOLUTION=#{size[:width]}x#{size[:height]}")
  end

  it "transcodes a video without audio" do
    transcode(:no_audio)

    expect(master).to include("RESOLUTION=1280x720")
    expect(master).not_to include("mp4a")
  end

  it "produces one even-sized rendition for an odd sub-720 source" do
    transcode(:small_odd)

    expect(master).to include("RESOLUTION=852x478")
    expect(Dir[File.join(@out, "stream_478p", "seg_*.ts")]).not_to be_empty
  end

  it "handles a very short clip" do
    transcode(:short)

    expect(Dir[File.join(@out, "stream_*", "seg_000.ts")]).not_to be_empty
  end

  it "raises TranscodeError with ffmpeg's stderr on a non-zero exit" do
    expect { transcode(:hd, encoder: "not_an_encoder") }
      .to raise_error(Video::TranscodeError, /not_an_encoder|Unknown encoder/)
  end

  it "kills ffmpeg and raises TranscodeError when the timeout passes" do
    expect { transcode(:hd, timeout: 0.2) }.to raise_error(Video::TranscodeError, /timed out/)
  end

  it "derives the default timeout from the duration" do
    transcoder = described_class.new(encoder: "libx264")
    probe = Video::Probe::Result.new(duration: 60.0, width: 1920, height: 1080, audio: true)

    expect(transcoder.default_timeout(probe))
      .to eq(60.0 * described_class::TIMEOUT_FACTOR + described_class::TIMEOUT_PADDING)
  end
end
```

- [ ] **Step 2: Run to verify it fails**

Run: `bundle exec rspec spec/services/video/transcoder_spec.rb`
Expected: FAIL with `uninitialized constant Video::Transcoder`

- [ ] **Step 3: Implement**

```ruby
# frozen_string_literal: true

require "open3"

module Video
  # Runs one HLS transcode of a local file into an empty directory. Kills
  # ffmpeg if it runs past the timeout (a hung encode must not hold the
  # worker's only thread forever) and turns failures into TranscodeError, which
  # the job retries.
  class Transcoder
    TIMEOUT_FACTOR = 4
    TIMEOUT_PADDING = 10.minutes
    STDERR_TAIL_LINES = 20

    def initialize(encoder: EncoderSelector.call, timeout: nil)
      @encoder = encoder
      @timeout = timeout
    end

    def call(input:, output_dir:, probe: Probe.call(input))
      command = HlsCommand.build(input:, output_dir:, encoder: @encoder, probe:)
      run(command, @timeout || default_timeout(probe))
      probe
    end

    def default_timeout(probe)
      probe.duration * TIMEOUT_FACTOR + TIMEOUT_PADDING
    end

    private

    def run(command, timeout)
      Open3.popen3(*command) do |stdin, stdout, stderr, wait|
        stdin.close
        # Drain both pipes on threads so a chatty ffmpeg can't block on a full pipe.
        out_reader = Thread.new { stdout.read }
        err_reader = Thread.new { stderr.read }

        unless wait.join(timeout)
          Process.kill("KILL", wait.pid)
          wait.join
          raise TranscodeError, "ffmpeg timed out after #{timeout.round}s"
        end

        out_reader.join
        status = wait.value
        next if status.success?

        tail = err_reader.value.to_s.lines.last(STDERR_TAIL_LINES).join
        raise TranscodeError, "ffmpeg exited with #{status.exitstatus}: #{tail}"
      ensure
        # If this thread is interrupted (worker shutdown), don't leave ffmpeg running.
        begin
          Process.kill("KILL", wait.pid) if wait&.alive?
        rescue Errno::ESRCH
          nil
        end
      end
    end
  end
end
```

- [ ] **Step 4: Run to verify it passes**

Run: `bundle exec rspec spec/services/video/transcoder_spec.rb`
Expected: 0 failures (roughly 10–30 s; these are real transcodes)

- [ ] **Step 5: Commit**

```bash
git add app/services/video/transcoder.rb spec/services/video/transcoder_spec.rb
git commit -m "Add Video::Transcoder (phase 5)"
```

---

### Task 5: `Video::PosterExtractor`

**Files:**
- Create: `app/services/video/poster_extractor.rb`
- Test: `spec/services/video/poster_extractor_spec.rb`

**Interfaces:**
- Produces: `Video::PosterExtractor.call(path, duration:) → String` (binary JPEG bytes). Raises `Video::TranscodeError` if no frame can be read. Constant `POSITION = 0.1`.

The spec says "10% of the duration (or 1 s for very short videos)". Seeking 1 s into a 1-second clip returns no frame, so this plan uses 10% always, with a fallback to the first frame if that position yields nothing.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"
require "vips"

RSpec.describe Video::PosterExtractor do
  def decode(bytes) = Vips::Image.new_from_buffer(bytes, "")

  it "returns a JPEG frame at the video's display size" do
    bytes = described_class.call(VideoClips.path(:hd), duration: VideoClips::SECONDS)
    image = decode(bytes)

    expect(bytes.byteslice(0, 2).bytes).to eq([0xFF, 0xD8]) # JPEG magic
    expect([image.width, image.height]).to eq(VideoClips::SIZES[:hd].values_at(:width, :height))
  end

  it "returns an upright frame for a rotated video" do
    image = decode(described_class.call(VideoClips.path(:portrait), duration: VideoClips::SECONDS))

    expect([image.width, image.height]).to eq(VideoClips::SIZES[:portrait].values_at(:width, :height))
  end

  it "works for a very short clip" do
    bytes = described_class.call(VideoClips.path(:short), duration: VideoClips::SHORT_SECONDS)

    expect(bytes).not_to be_empty
  end

  it "falls back to the first frame when the position is past the end" do
    bytes = described_class.call(VideoClips.path(:short), duration: VideoClips::SHORT_SECONDS * 100)

    expect(bytes).not_to be_empty
  end

  it "raises TranscodeError when no frame can be read" do
    expect { described_class.call(VideoClips.path(:not_video), duration: 1.0) }
      .to raise_error(Video::TranscodeError)
  end
end
```

- [ ] **Step 2: Run to verify it fails**

Run: `bundle exec rspec spec/services/video/poster_extractor_spec.rb`
Expected: FAIL with `uninitialized constant Video::PosterExtractor`

- [ ] **Step 3: Implement**

```ruby
# frozen_string_literal: true

require "open3"

module Video
  # Grabs one frame as JPEG bytes for the poster. 10% in usually skips black
  # intro frames. If that position yields nothing (the duration was wrong, or
  # the clip is tiny), the first frame is used instead.
  class PosterExtractor
    POSITION = 0.1

    def self.call(path, duration:)
      frame_at(path, duration * POSITION).presence ||
        frame_at(path, 0).presence ||
        raise(TranscodeError, "could not extract a poster frame")
    end

    def self.frame_at(path, seconds)
      out, _err, _status = Open3.capture3(
        "ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error",
        "-ss", seconds.to_s, "-i", path.to_s,
        "-frames:v", "1", "-q:v", "2", "-f", "image2", "-c:v", "mjpeg", "-",
        binmode: true
      )
      out
    end
  end
end
```

- [ ] **Step 4: Run to verify it passes**

Run: `bundle exec rspec spec/services/video/poster_extractor_spec.rb`
Expected: 5 examples, 0 failures

- [ ] **Step 5: Commit**

```bash
git add app/services/video/poster_extractor.rb spec/services/video/poster_extractor_spec.rb
git commit -m "Add Video::PosterExtractor (phase 5)"
```

---

### Task 6: `Video::HlsPublisher`

**Files:**
- Create: `app/services/video/hls_publisher.rb`
- Test: `spec/services/video/hls_publisher_spec.rb`

**Interfaces:**
- Produces: `Video::HlsPublisher.new(service: ActiveStorage::Blob.service)` with:
  - `#publish(dir, prefix) → String` (the master key `"#{prefix}master.m3u8"`)
  - `#delete(prefix)`
  - `#check!(prefix)`: writes and deletes a probe object
  - All three raise `Video::StorageUnavailable` on any storage error.
- Constant `CONTENT_TYPES`.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::HlsPublisher do
  let(:service) { ActiveStorage::Blob.service }
  let(:prefix) { "media/spec-#{SecureRandom.hex(4)}/hls/attempt-1/" }
  let(:publisher) { described_class.new(service:) }

  around do |example|
    Dir.mktmpdir("hls") do |dir|
      @dir = dir
      FileUtils.mkdir_p(File.join(dir, "stream_720p"))
      File.write(File.join(dir, "master.m3u8"), "#EXTM3U\n")
      File.write(File.join(dir, "stream_720p", "index.m3u8"), "#EXTM3U\n")
      File.write(File.join(dir, "stream_720p", "seg_000.ts"), "ts")
      File.write(File.join(dir, "stream_720p", "seg_001.ts"), "ts")
      example.run
    end
  end

  def record_uploads
    uploads = []
    allow(service).to receive(:upload).and_wrap_original do |original, key, io, **options|
      uploads << [key, options[:content_type]]
      original.call(key, io, **options)
    end
    uploads
  end

  it "uploads every file under the prefix and returns the master key" do
    master_key = publisher.publish(@dir, prefix)

    expect(master_key).to eq("#{prefix}#{Video::HlsCommand::MASTER_PLAYLIST}")
    expect(service.exist?("#{prefix}stream_720p/seg_001.ts")).to be(true)
    expect(service.exist?(master_key)).to be(true)
  end

  it "uploads segments first and the master playlist last" do
    uploads = record_uploads
    publisher.publish(@dir, prefix)
    keys = uploads.map(&:first)

    expect(keys.last).to eq("#{prefix}master.m3u8")
    last_segment = keys.rindex { |k| k.end_with?(".ts") }
    first_playlist = keys.index { |k| k.end_with?(".m3u8") }
    expect(last_segment).to be < first_playlist
  end

  it "sets HLS content types" do
    uploads = record_uploads
    publisher.publish(@dir, prefix)
    types = uploads.to_h

    expect(types["#{prefix}master.m3u8"]).to eq("application/vnd.apple.mpegurl")
    expect(types["#{prefix}stream_720p/seg_000.ts"]).to eq("video/mp2t")
  end

  it "deletes everything under a prefix" do
    publisher.publish(@dir, prefix)
    publisher.delete(prefix)

    expect(service.exist?("#{prefix}master.m3u8")).to be(false)
    expect(service.exist?("#{prefix}stream_720p/seg_000.ts")).to be(false)
  end

  it "check! leaves nothing behind" do
    publisher.check!(prefix)

    expect(service.exist?("#{prefix}#{described_class::CHECK_OBJECT}")).to be(false)
  end

  it "raises StorageUnavailable when an upload fails" do
    allow(service).to receive(:upload).and_raise(Errno::ECONNREFUSED)

    expect { publisher.publish(@dir, prefix) }.to raise_error(Video::StorageUnavailable)
    expect { publisher.check!(prefix) }.to raise_error(Video::StorageUnavailable)
  end
end
```

- [ ] **Step 2: Run to verify it fails**

Run: `bundle exec rspec spec/services/video/hls_publisher_spec.rb`
Expected: FAIL with `uninitialized constant Video::HlsPublisher`

- [ ] **Step 3: Implement**

```ruby
# frozen_string_literal: true

module Video
  # Copies a finished HLS output directory into storage through the Active
  # Storage service (Disk in tests, S3-compatible in dev/prod). Segments go
  # first and playlists last, master last of all, so a playlist never points
  # at a segment that isn't there yet. Any storage error becomes
  # StorageUnavailable, which the job retries.
  class HlsPublisher
    CONTENT_TYPES = {
      ".m3u8" => "application/vnd.apple.mpegurl",
      ".ts" => "video/mp2t"
    }.freeze
    CHECK_OBJECT = ".write-check"

    def initialize(service: ActiveStorage::Blob.service)
      @service = service
    end

    def publish(dir, prefix)
      files = Dir.glob("**/*", base: dir.to_s).select { |f| File.file?(File.join(dir.to_s, f)) }
      playlists, others = files.partition { |f| f.end_with?(".m3u8") }
      master, variants = playlists.partition { |f| f == HlsCommand::MASTER_PLAYLIST }

      guard do
        (others.sort + variants.sort + master).each { |relative| upload(dir, relative, prefix) }
      end
      "#{prefix}#{HlsCommand::MASTER_PLAYLIST}"
    end

    def delete(prefix)
      guard { @service.delete_prefixed(prefix) }
    end

    # Fails fast (before a long transcode) if storage can't be written.
    def check!(prefix)
      key = "#{prefix}#{CHECK_OBJECT}"
      guard do
        @service.upload(key, StringIO.new("ok"), content_type: "text/plain")
        @service.delete(key)
      end
    end

    private

    def upload(dir, relative, prefix)
      File.open(File.join(dir.to_s, relative), "rb") do |io|
        @service.upload("#{prefix}#{relative}", io, content_type: CONTENT_TYPES[File.extname(relative)])
      end
    end

    def guard
      yield
    rescue StandardError => e
      raise StorageUnavailable, "#{e.class}: #{e.message}"
    end
  end
end
```

- [ ] **Step 4: Run to verify it passes**

Run: `bundle exec rspec spec/services/video/hls_publisher_spec.rb`
Expected: 6 examples, 0 failures

- [ ] **Step 5: Commit**

```bash
git add app/services/video/hls_publisher.rb spec/services/video/hls_publisher_spec.rb
git commit -m "Add Video::HlsPublisher (phase 5)"
```

---

### Task 7: Development storage (RustFS) and development Solid Queue

MinIO's community images are no longer published (Docker Hub returns 404; quay.io has no tags). This task uses **RustFS** instead: an S3-compatible server under Apache 2.0, image `rustfs/rustfs:1.0.0` (amd64 and arm64). It is set up through the standard S3 API with `aws-sdk-s3`, so the same rake task works against AWS S3 too.

**Files:**
- Modify: `Gemfile` (add `aws-sdk-s3`; fix the dotenv comment, which still mentions Mux)
- Create: `docker-compose.yml`
- Modify: `config/storage.yml`
- Create: `lib/tasks/dev_storage.rake`
- Modify: `config/environments/development.rb`
- Modify: `config/database.yml` (development queue DB)
- Modify: `config/application.rb` (`config.x.hls_base_url`)
- Modify: `.env` (local only, never committed)

**Interfaces:**
- Produces: Active Storage service `:rustfs` (development default); `Rails.configuration.x.hls_base_url` (String ending in `/`); `bin/rails dev_storage:setup`; the development queue adapter is Solid Queue.
- ENV: `S3_ENDPOINT` (default `http://localhost:9000`), `S3_ACCESS_KEY`, `S3_SECRET_KEY`, `S3_BUCKET` (default `cohortly`), `HLS_BASE_URL`, `APP_ORIGIN` (default `http://localhost:3000`).

- [ ] **Step 1: Gems**

In `Gemfile`, after the `image_processing` gem:

```ruby
# S3-compatible storage for Active Storage and HLS output [https://github.com/aws/aws-sdk-ruby]
gem "aws-sdk-s3", require: false
```

Change the dotenv comment to:

```ruby
  # Load local secrets (e.g. S3_ACCESS_KEY) from .env [https://github.com/bkeepers/dotenv]
```

Run: `bundle install`
Expected: `Bundle complete!`

- [ ] **Step 2: Local credentials**

Append to `.env` without printing the secret. Leave the existing Mux lines alone; the user decides whether to remove them.

```bash
printf '\nS3_ACCESS_KEY=cohortly-dev\nS3_SECRET_KEY=%s\nHLS_BASE_URL=http://localhost:9000/cohortly/\n' "$(openssl rand -hex 20)" >> .env
grep -c '^S3_' .env
```
Expected: `2`

- [ ] **Step 3: docker-compose.yml**

```yaml
# Development-only S3-compatible storage. `docker compose up -d`, then
# `bin/rails dev_storage:setup` once. Keys come from .env (compose reads it).
services:
  s3:
    image: rustfs/rustfs:1.0.0
    ports:
      - "9000:9000" # S3 API
      - "9001:9001" # web console
    environment:
      RUSTFS_ACCESS_KEY: ${S3_ACCESS_KEY}
      RUSTFS_SECRET_KEY: ${S3_SECRET_KEY}
      RUSTFS_ADDRESS: 0.0.0.0:9000
      RUSTFS_CONSOLE_ADDRESS: 0.0.0.0:9001
      RUSTFS_CONSOLE_ENABLE: "true"
      RUSTFS_VOLUMES: /data
    volumes:
      - rustfs-data:/data

volumes:
  rustfs-data:
```

- [ ] **Step 4: storage.yml**

Replace the commented `amazon:` block in `config/storage.yml` with:

```yaml
# Development: RustFS from docker-compose.yml (S3-compatible). Keys from .env.
rustfs:
  service: S3
  endpoint: <%= ENV.fetch("S3_ENDPOINT", "http://localhost:9000") %>
  access_key_id: <%= ENV["S3_ACCESS_KEY"] %>
  secret_access_key: <%= ENV["S3_SECRET_KEY"] %>
  region: us-east-1
  bucket: <%= ENV.fetch("S3_BUCKET", "cohortly") %>
  force_path_style: true

# Production: AWS S3. Set the secrets with bin/rails credentials:edit
# (aws:access_key_id|secret_access_key). Switching production.rb to :amazon is
# a deploy step, not part of this phase.
amazon:
  service: S3
  access_key_id: <%= Rails.application.credentials.dig(:aws, :access_key_id) %>
  secret_access_key: <%= Rails.application.credentials.dig(:aws, :secret_access_key) %>
  region: <%= ENV.fetch("AWS_REGION", "us-east-1") %>
  bucket: <%= ENV.fetch("S3_BUCKET", "cohortly-production") %>
```

- [ ] **Step 5: HLS base URL**

In `config/application.rb`, inside the class body after `config.load_defaults 8.1`:

```ruby
    # Public base URL of the bucket (or CDN) serving HLS; hls_key is appended.
    config.x.hls_base_url = ENV.fetch("HLS_BASE_URL", "http://localhost:9000/cohortly/")
```

- [ ] **Step 6: Development storage and queue**

In `config/environments/development.rb`, change `config.active_storage.service = :local` to `:rustfs`. Existing local blobs keep working because each blob stores its own `service_name`. Add below it:

```ruby
  # Run jobs through Solid Queue like production (workers: bin/jobs, or
  # SOLID_QUEUE_IN_PUMA=1 bin/dev to run them inside Puma).
  config.active_job.queue_adapter = :solid_queue
  config.solid_queue.connects_to = { database: { writing: :queue } }
```

In `config/database.yml`, replace the `development:` block with:

```yaml
development:
  primary:
    <<: *default
    database: storage/development.sqlite3
  queue:
    <<: *default
    database: storage/development_queue.sqlite3
    migrations_paths: db/queue_migrate
```

Run: `bin/rails db:prepare`
Expected: creates `storage/development_queue.sqlite3` from `db/queue_schema.rb`, no errors.

- [ ] **Step 7: Bucket setup task**

`lib/tasks/dev_storage.rake`:

```ruby
# frozen_string_literal: true

# Creates the development bucket and makes only HLS output public, via the
# standard S3 API (works against RustFS, MinIO or AWS alike).
namespace :dev_storage do
  desc "Create the S3 bucket, allow public reads of media/*/hls/*, and allow CORS GETs from the app"
  task setup: :environment do
    require "aws-sdk-s3"

    service = ActiveStorage::Blob.services.fetch(:rustfs)
    client = service.client.client
    bucket = service.bucket.name

    client.create_bucket(bucket:) unless service.bucket.exists?

    policy = {
      Version: "2012-10-17",
      Statement: [{
        Effect: "Allow",
        Principal: "*",
        Action: ["s3:GetObject"],
        Resource: ["arn:aws:s3:::#{bucket}/media/*/hls/*"]
      }]
    }
    client.put_bucket_policy(bucket:, policy: policy.to_json)

    # hls.js fetches playlists and segments with XHR, so the app's origin
    # must be allowed to read them cross-origin.
    client.put_bucket_cors(bucket:, cors_configuration: {
      cors_rules: [{
        allowed_origins: [ENV.fetch("APP_ORIGIN", "http://localhost:3000")],
        allowed_methods: %w[GET HEAD],
        allowed_headers: ["*"],
        max_age_seconds: 3000
      }]
    })

    puts "Bucket #{bucket}: public read on media/*/hls/*, CORS for #{ENV.fetch('APP_ORIGIN', 'http://localhost:3000')}"
  end
end
```

- [ ] **Step 8: Start RustFS and run the setup**

Docker Desktop must be running (`open -a Docker`, then wait for `docker info` to succeed).

```bash
docker compose up -d
bin/rails dev_storage:setup
```
Expected: `Bucket cohortly: public read on media/*/hls/*, CORS for http://localhost:3000`

- [ ] **Step 9: Verify public read, privacy, and CORS**

```bash
bin/rails runner '
  s = ActiveStorage::Blob.service
  s.upload("media/0/hls/check.txt", StringIO.new("ok"), content_type: "text/plain")
  s.upload("private-check.txt", StringIO.new("secret"), content_type: "text/plain")'
curl -s -o /dev/null -w "public:%{http_code}\n" http://localhost:9000/cohortly/media/0/hls/check.txt
curl -s -o /dev/null -w "private:%{http_code}\n" http://localhost:9000/cohortly/private-check.txt
curl -s -D - -o /dev/null -H "Origin: http://localhost:3000" http://localhost:9000/cohortly/media/0/hls/check.txt | grep -i '^access-control-allow-origin'
bin/rails runner 's = ActiveStorage::Blob.service; s.delete("media/0/hls/check.txt"); s.delete("private-check.txt")'
```
Expected:
```
public:200
private:403
access-control-allow-origin: http://localhost:3000
```

**If any of the three lines differs, STOP.** Report the output to the user and do not switch storage servers or weaken the policy on your own. RustFS's support for bucket policies and CORS was not confirmed while this plan was written, so this check is the gate.

- [ ] **Step 10: Run the suite**

Run: `bundle exec rspec`
Expected: 0 failures (the test env still uses the `:test` Disk service)

- [ ] **Step 11: Commit**

```bash
git add Gemfile Gemfile.lock docker-compose.yml config/storage.yml lib/tasks/dev_storage.rake config/environments/development.rb config/database.yml config/application.rb
git commit -m "Add RustFS dev storage and Solid Queue in development (phase 5)"
```

---

### Task 8: MediaFile columns, status, poster, size caps, playback URL

**Files:**
- Create: `db/migrate/<timestamp>_add_transcoding_to_media_files.rb` (via generator)
- Modify: `app/models/media_file.rb`
- Test: `spec/models/media_file_spec.rb`

**Interfaces:**
- Produces:
  - Columns: `status` (string, default `"ready"`, not null), `hls_key` (string), `duration` (float), `transcode_attempts` (integer, default 0, not null), `failure_reason` (text).
  - `enum :status` (`processing`/`ready`/`failed`, string-backed); `has_one_attached :poster`.
  - Constants `VIDEO_SIZE_LIMIT = 2.gigabytes` and `AUDIO_SIZE_LIMIT = 99.megabytes`; `AUDIOVISUAL_SIZE_LIMIT` is removed.
  - `#video?`, `#hls_root → "media/<id>/hls/"`, `#hls_attempt_prefix(n) → "media/<id>/hls/attempt-<n>/"`, `#playback_url → String | nil`, `#mark_failed!(reason)`, `#finish_transcode!(hls_key:, duration:, poster_bytes:)`.

- [ ] **Step 1: Write the failing specs**

Append to `spec/models/media_file_spec.rb`, inside the top-level `describe`:

```ruby
  describe "video and audio size limits" do
    it "accepts a video at VIDEO_SIZE_LIMIT and rejects one byte more" do
      media_file = attach(MediaFile.new, content_type: "video/mp4", filename: "clip.mp4")
      allow(media_file.file.blob).to receive(:byte_size).and_return(MediaFile::VIDEO_SIZE_LIMIT)
      expect(media_file).to be_valid

      allow(media_file.file.blob).to receive(:byte_size).and_return(MediaFile::VIDEO_SIZE_LIMIT + 1)
      expect(media_file).not_to be_valid
    end

    it "keeps audio at AUDIO_SIZE_LIMIT" do
      media_file = attach(MediaFile.new, content_type: "audio/mpeg", filename: "a.mp3")
      allow(media_file.file.blob).to receive(:byte_size).and_return(MediaFile::AUDIO_SIZE_LIMIT + 1)

      expect(media_file).not_to be_valid
    end
  end

  describe "status" do
    it "defaults to ready" do
      expect(MediaFile.new).to be_ready
    end
  end

  describe "storage keys" do
    it "builds the HLS root and attempt prefixes from the id" do
      media_file = MediaFile.create!

      expect(media_file.hls_root).to eq("media/#{media_file.id}/hls/")
      expect(media_file.hls_attempt_prefix(2)).to eq("media/#{media_file.id}/hls/attempt-2/")
    end
  end

  describe "#playback_url" do
    it "joins the HLS base URL and hls_key when ready" do
      media_file = MediaFile.new(status: "ready", hls_key: "media/1/hls/attempt-1/master.m3u8")

      expect(media_file.playback_url).to eq("#{Rails.configuration.x.hls_base_url}media/1/hls/attempt-1/master.m3u8")
    end

    it "is nil while processing or without a key" do
      expect(MediaFile.new(status: "processing", hls_key: "k").playback_url).to be_nil
      expect(MediaFile.new(status: "ready").playback_url).to be_nil
    end
  end

  describe "#mark_failed!" do
    it "sets failed with a reason" do
      media_file = MediaFile.create!(status: "processing")
      media_file.mark_failed!("ffmpeg exploded")

      expect(media_file.reload).to be_failed
      expect(media_file.failure_reason).to eq("ffmpeg exploded")
    end
  end

  describe "#finish_transcode!" do
    it "attaches the poster, runs the image pipeline on it, and marks ready" do
      media_file = MediaFile.create!(status: "processing")
      poster = Vips::Image.black(320, 180).jpegsave_buffer

      media_file.finish_transcode!(hls_key: "media/x/master.m3u8", duration: 3.0, poster_bytes: poster)
      media_file.reload

      expect(media_file).to be_ready
      expect(media_file.hls_key).to eq("media/x/master.m3u8")
      expect(media_file.duration).to eq(3.0)
      expect(media_file.poster).to be_attached
      expect(media_file.blurhash).to be_present
      expect([media_file.width, media_file.height]).to eq([320, 180])
      expect(media_file.background_color).to be_present
    end
  end
```

- [ ] **Step 2: Run to verify it fails**

Run: `bundle exec rspec spec/models/media_file_spec.rb`
Expected: FAIL (`uninitialized constant MediaFile::VIDEO_SIZE_LIMIT`, unknown attribute `status`, …)

- [ ] **Step 3: Migration**

Run: `bin/rails generate migration AddTranscodingToMediaFiles`

Fill it in:

```ruby
class AddTranscodingToMediaFiles < ActiveRecord::Migration[8.1]
  def change
    # Existing rows (and all images) are ready; videos switch to processing on upload.
    add_column :media_files, :status, :string, null: false, default: "ready"
    add_column :media_files, :hls_key, :string
    add_column :media_files, :duration, :float
    add_column :media_files, :transcode_attempts, :integer, null: false, default: 0
    add_column :media_files, :failure_reason, :text
    add_index :media_files, :status
  end
end
```

Run: `bin/rails db:migrate`
Expected: `db/schema.rb` gains the five columns and the index.

- [ ] **Step 4: Model changes**

In `app/models/media_file.rb`:

Replace the size constants and their comment with:

```ruby
  # Size caps: 40 MB for images (raised from Mastodon's 16 MB), 2 GB for video
  # (transcoded in the background, Phase 5), 99 MB for audio.
  IMAGE_SIZE_LIMIT = 40.megabytes
  VIDEO_SIZE_LIMIT = 2.gigabytes
  AUDIO_SIZE_LIMIT = 99.megabytes
```

Below `has_one_attached :file … end`, add:

```ruby
  # A frame from the video, shown before playback and while processing.
  has_one_attached :poster

  # Videos move processing → ready (or failed) as TranscodeVideoJob runs.
  # Images and audio are always ready.
  enum :status, { processing: "processing", ready: "ready", failed: "failed" }, default: "ready"
```

Add these public methods above `private`:

```ruby
  def video?
    file.attached? && VIDEO_MIME_TYPES.include?(file.blob.content_type)
  end

  # Storage prefix for all of this file's HLS output (every attempt).
  def hls_root
    "media/#{id}/hls/"
  end

  # Each transcode attempt writes to its own folder, so a half-finished retry
  # never overwrites the version being played.
  def hls_attempt_prefix(attempt)
    "#{hls_root}attempt-#{attempt}/"
  end

  def playback_url
    return unless ready? && hls_key.present?

    "#{Rails.configuration.x.hls_base_url}#{hls_key}"
  end

  def mark_failed!(reason)
    update!(status: "failed", failure_reason: reason)
  end

  # Called by TranscodeVideoJob once the HLS output is published. The poster
  # goes through the same image pipeline as uploads, so videos get a blurhash,
  # dimensions and background color too.
  def finish_transcode!(hls_key:, duration:, poster_bytes:)
    context = MediaProcessing::Context.new(bytes: poster_bytes)
    MediaProcessing.image_pipeline.handle(context)

    update!(
      poster: { io: StringIO.new(context.bytes), filename: "poster.jpg", content_type: "image/jpeg" },
      status: "ready", hls_key:, duration:, failure_reason: nil,
      blurhash: context.blurhash, width: context.width, height: context.height,
      background_color: context.background_color
    )
  end
```

Replace `size_limit` and its comment with:

```ruby
  def size_limit
    content_type = file.blob.content_type
    if IMAGE_MIME_TYPES.include?(content_type) then IMAGE_SIZE_LIMIT
    elsif VIDEO_MIME_TYPES.include?(content_type) then VIDEO_SIZE_LIMIT
    else AUDIO_SIZE_LIMIT
    end
  end
```

- [ ] **Step 5: Run to verify it passes**

Run: `bundle exec rspec spec/models/media_file_spec.rb`
Expected: 0 failures

- [ ] **Step 6: Run the suite**

Run: `bundle exec rspec`
Expected: 0 failures

- [ ] **Step 7: Commit**

```bash
git add db/migrate db/schema.rb app/models/media_file.rb spec/models/media_file_spec.rb
git commit -m "Add transcoding status, poster and 2 GB video cap to media files (phase 5)"
```

---

### Task 9: `TranscodeVideoJob` and queue configuration

**Files:**
- Create: `app/jobs/transcode_video_job.rb`
- Modify: `config/queue.yml`
- Modify: `config/environments/test.rb`
- Test: `spec/jobs/transcode_video_job_spec.rb`

**Interfaces:**
- Consumes: everything in Tasks 1–8.
- Produces: `TranscodeVideoJob.perform_later(media_file)` on queue `transcode`; `TranscodeVideoJob::RETRY_ATTEMPTS = 3`.

Job-level decisions that refine the spec:
- The job returns immediately unless the record is a video in `processing`. This makes duplicate enqueues (for example from the sweeper) harmless.
- The job records `duration` right after probing, so the sweeper's threshold can use it while the transcode is still running.
- If the file is replaced while the job runs, the finished result is dropped. The new upload's own job wins.
- Attempt 1 deletes everything under `media/<id>/hls/` first, which removes the output of a replaced upload.

- [ ] **Step 1: Test adapter**

In `config/environments/test.rb`, add after the Active Storage line:

```ruby
  # Jobs are collected, not run, unless a spec performs them explicitly.
  config.active_job.queue_adapter = :test
```

- [ ] **Step 2: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe TranscodeVideoJob, type: :job do
  include ActiveJob::TestHelper

  let(:service) { ActiveStorage::Blob.service }

  before { allow(Video::EncoderSelector).to receive(:call).and_return("libx264") }

  # identify: false keeps the declared type, so a spoofed upload really arrives
  # as video/mp4 (the way a client lying about its file would).
  def create_video(clip = :hd, content_type: "video/mp4")
    MediaFile.create!(file: { io: File.open(VideoClips.path(clip)), filename: "clip.mp4", content_type:, identify: false })
  end

  it "is queued on the transcode queue" do
    expect(described_class.new.queue_name).to eq("transcode")
  end

  it "publishes HLS, records the poster and metadata, and marks the file ready" do
    media_file = create_video
    described_class.perform_now(media_file)
    media_file.reload

    expect(media_file).to be_ready
    expect(media_file.hls_key).to eq("#{media_file.hls_attempt_prefix(1)}#{Video::HlsCommand::MASTER_PLAYLIST}")
    expect(service.exist?(media_file.hls_key)).to be(true)
    expect(media_file.duration).to be_within(0.1).of(VideoClips::SECONDS)
    expect(media_file.transcode_attempts).to eq(1)
    expect(media_file.poster).to be_attached
    expect(media_file.blurhash).to be_present
    expect([media_file.width, media_file.height]).to eq(VideoClips::SIZES[:hd].values_at(:width, :height))
  end

  it "deletes older attempt folders after publishing" do
    media_file = create_video
    media_file.update_columns(transcode_attempts: 1)
    stale = "#{media_file.hls_attempt_prefix(1)}master.m3u8"
    service.upload(stale, StringIO.new("old"))

    described_class.perform_now(media_file)

    expect(media_file.reload.hls_key).to start_with(media_file.hls_attempt_prefix(2))
    expect(service.exist?(stale)).to be(false)
  end

  it "clears leftover HLS output on the first attempt" do
    media_file = create_video
    leftover = "#{media_file.hls_attempt_prefix(7)}master.m3u8"
    service.upload(leftover, StringIO.new("from a replaced upload"))

    described_class.perform_now(media_file)

    expect(service.exist?(leftover)).to be(false)
  end

  it "does nothing for a file that is not processing" do
    media_file = create_video
    media_file.update_columns(status: "ready")
    allow(Video::Transcoder).to receive(:new)

    described_class.perform_now(media_file)

    expect(Video::Transcoder).not_to have_received(:new)
    expect(media_file.reload.transcode_attempts).to eq(0)
  end

  it "fails a spoofed non-video immediately, without retrying" do
    media_file = create_video(:not_video)

    perform_enqueued_jobs { described_class.perform_later(media_file) }
    media_file.reload

    expect(media_file).to be_failed
    expect(media_file.failure_reason).to be_present
    expect(media_file.transcode_attempts).to eq(1)
  end

  it "retries transcode errors, then marks the file failed" do
    media_file = create_video
    transcoder = instance_double(Video::Transcoder)
    allow(transcoder).to receive(:call).and_raise(Video::TranscodeError, "ffmpeg exploded")
    allow(Video::Transcoder).to receive(:new).and_return(transcoder)

    perform_enqueued_jobs { described_class.perform_later(media_file) }
    media_file.reload

    expect(media_file).to be_failed
    expect(media_file.failure_reason).to include("ffmpeg exploded")
    expect(media_file.transcode_attempts).to eq(described_class::RETRY_ATTEMPTS)
  end

  it "retries when storage is down, before transcoding" do
    media_file = create_video
    allow(service).to receive(:upload).and_raise(Errno::ECONNREFUSED)
    allow(Video::Transcoder).to receive(:new)

    perform_enqueued_jobs { described_class.perform_later(media_file) }

    expect(media_file.reload).to be_failed
    expect(Video::Transcoder).not_to have_received(:new)
  end

  it "drops the result if the file was replaced while transcoding" do
    media_file = create_video
    allow(Video::HlsPublisher).to receive(:new).and_wrap_original do |original, *args|
      publisher = original.call(*args)
      allow(publisher).to receive(:publish).and_wrap_original do |publish, *publish_args|
        MediaFile.find(media_file.id).update!(
          file: { io: File.open(VideoClips.path(:short)), filename: "new.mp4", content_type: "video/mp4" }
        )
        publish.call(*publish_args)
      end
      publisher
    end

    described_class.perform_now(media_file)
    media_file.reload

    expect(media_file).to be_processing
    expect(media_file.hls_key).to be_nil
  end
end
```

The last example relies on Task 10's upload hook, which resets `status` to `processing`. Until Task 10 lands, the replacement leaves the status as it was, so **mark that one example `pending "needs Task 10 upload hook"` in this task and remove the `pending` in Task 10.**

- [ ] **Step 3: Run to verify it fails**

Run: `bundle exec rspec spec/jobs/transcode_video_job_spec.rb`
Expected: FAIL with `uninitialized constant TranscodeVideoJob`

- [ ] **Step 4: Implement the job**

`app/jobs/transcode_video_job.rb`:

```ruby
# frozen_string_literal: true

# Transcodes one uploaded video to HLS and publishes it. One attempt =
# download → probe → transcode → poster → publish → mark ready. Each attempt
# writes to its own storage folder and only the final update makes it
# visible, so running the job twice is safe.
class TranscodeVideoJob < ApplicationJob
  RETRY_ATTEMPTS = 3

  queue_as :transcode

  retry_on Video::TranscodeError, Video::StorageUnavailable,
           attempts: RETRY_ATTEMPTS, wait: :polynomially_longer do |job, error|
    job.arguments.first.mark_failed!(error.message)
  end

  # Not a video (or unreadable): retrying can't help.
  discard_on Video::InvalidInput do |job, error|
    job.arguments.first.mark_failed!(error.message)
  end

  def perform(media_file)
    return unless media_file.video? && media_file.processing?

    blob = media_file.file.blob
    media_file.update!(transcode_attempts: media_file.transcode_attempts + 1)
    attempt = media_file.transcode_attempts

    publisher = Video::HlsPublisher.new
    publisher.check!(media_file.hls_root)
    publisher.delete(media_file.hls_root) if attempt == 1

    Dir.mktmpdir("transcode") do |dir|
      blob.open(tmpdir: dir) do |source|
        probe = Video::Probe.call(source.path)
        media_file.update!(duration: probe.duration)

        output_dir = File.join(dir, "out")
        FileUtils.mkdir_p(output_dir)
        Video::Transcoder.new.call(input: source.path, output_dir:, probe:)
        poster = Video::PosterExtractor.call(source.path, duration: probe.duration)
        master_key = publisher.publish(output_dir, media_file.hls_attempt_prefix(attempt))

        # A new upload replaced this file mid-transcode: its own job wins.
        media_file.reload
        return unless media_file.file.blob == blob

        media_file.finish_transcode!(hls_key: master_key, duration: probe.duration, poster_bytes: poster)
        (1...attempt).each { |old| publisher.delete(media_file.hls_attempt_prefix(old)) }
      end
    end
  end
end
```

- [ ] **Step 5: Queue configuration**

In `config/queue.yml`, replace the `workers:` list under `default: &default` with:

```yaml
  workers:
    # Everything except transcoding (mailers, Active Storage analysis, recurring jobs).
    - queues: [default]
      threads: 3
      processes: <%= ENV.fetch("JOB_CONCURRENCY", 1) %>
      polling_interval: 1
    # One ffmpeg per thread: it already uses every core. Scale with processes
    # (on this machine; SQLite keeps workers on one host).
    - queues: [transcode]
      threads: 1
      processes: <%= ENV.fetch("TRANSCODE_CONCURRENCY", 1) %>
      polling_interval: 1
```

- [ ] **Step 6: Run to verify it passes**

Run: `bundle exec rspec spec/jobs/transcode_video_job_spec.rb`
Expected: 0 failures, 1 pending

- [ ] **Step 7: Run the suite**

Run: `bundle exec rspec`
Expected: 0 failures

- [ ] **Step 8: Commit**

```bash
git add app/jobs/transcode_video_job.rb config/queue.yml config/environments/test.rb spec/jobs/transcode_video_job_spec.rb
git commit -m "Add TranscodeVideoJob on a dedicated transcode queue (phase 5)"
```

---

### Task 10: Enqueue on upload and replacement

**Files:**
- Modify: `app/models/media_file.rb`
- Test: `spec/models/media_file_spec.rb`, `spec/jobs/transcode_video_job_spec.rb` (remove `pending`)

**Interfaces:**
- Consumes: `TranscodeVideoJob.perform_later`.
- Produces: a new video upload (create or replace) sets `status: "processing"`, `transcode_attempts: 0`, and `hls_key`/`failure_reason`/`duration` to nil, then enqueues the job after commit. A non-video upload sets `status: "ready"` and `hls_key: nil`.

Active Storage uploads the new blob in its own `after_commit`, which is declared by `has_one_attached`, and clears `attachment_changes` there. With `load_defaults 8.1`, commit callbacks run in the order they are defined. So the upload happens first, and the decision to enqueue must be captured earlier, in `before_save`.

- [ ] **Step 1: Write the failing specs**

In `spec/models/media_file_spec.rb`, add `include ActiveJob::TestHelper` right after `RSpec.describe MediaFile … do`, then append:

```ruby
  describe "video transcoding hook" do
    def video_upload(clip = :short)
      { io: File.open(VideoClips.path(clip)), filename: "clip.mp4", content_type: "video/mp4" }
    end

    it "starts a new video as processing and enqueues the transcode" do
      media_file = nil

      expect { media_file = MediaFile.create!(file: video_upload) }
        .to have_enqueued_job(TranscodeVideoJob).on_queue("transcode")
      expect(media_file).to be_processing
    end

    it "leaves images ready and enqueues nothing" do
      png = Vips::Image.black(8, 8).pngsave_buffer

      expect { MediaFile.create!(file: { io: StringIO.new(png), filename: "a.png", content_type: "image/png" }) }
        .not_to have_enqueued_job(TranscodeVideoJob)
    end

    it "resets state and re-enqueues when the video is replaced" do
      media_file = MediaFile.create!(file: video_upload)
      media_file.update_columns(status: "failed", transcode_attempts: 3, failure_reason: "x", hls_key: "old")

      expect { media_file.update!(file: video_upload(:hd)) }.to have_enqueued_job(TranscodeVideoJob)
      expect(media_file.reload).to have_attributes(
        status: "processing", transcode_attempts: 0, failure_reason: nil, hls_key: nil
      )
    end

    it "does not enqueue on a save without a new upload" do
      media_file = MediaFile.create!(file: video_upload)

      expect { media_file.update!(description: "hi") }.not_to have_enqueued_job(TranscodeVideoJob)
    end

    it "marks a record ready again when a video is replaced by an image" do
      media_file = MediaFile.create!(file: video_upload)
      png = Vips::Image.black(8, 8).pngsave_buffer
      media_file.update!(file: { io: StringIO.new(png), filename: "a.png", content_type: "image/png" })

      expect(media_file.reload).to be_ready
    end

    it "uploads the blob before the job can run" do
      media_file = MediaFile.create!(file: video_upload)

      expect(ActiveStorage::Blob.service.exist?(media_file.file.blob.key)).to be(true)
    end
  end
```

- [ ] **Step 2: Run to verify it fails**

Run: `bundle exec rspec spec/models/media_file_spec.rb -e "video transcoding hook"`
Expected: FAIL (no job enqueued, status `ready`)

- [ ] **Step 3: Implement**

In `app/models/media_file.rb`, below `before_save :process_image`:

```ruby
  # Videos are transcoded in the background. The decision is taken before save
  # (while the pending upload is visible) and the job is enqueued after commit,
  # after Active Storage has uploaded the blob. Its after_commit is declared
  # earlier (has_one_attached), so it runs first.
  before_save :prepare_video_transcode
  after_commit :enqueue_transcode, on: %i[create update]
```

In the `private` section:

```ruby
  def prepare_video_transcode
    change = attachment_changes["file"]
    return unless change.is_a?(ActiveStorage::Attached::Changes::CreateOne)

    if VIDEO_MIME_TYPES.include?(change.blob.content_type)
      assign_attributes(status: "processing", transcode_attempts: 0,
                        hls_key: nil, failure_reason: nil, duration: nil)
      @transcode_pending = true
    else
      assign_attributes(status: "ready", hls_key: nil)
    end
  end

  def enqueue_transcode
    return unless @transcode_pending

    @transcode_pending = false
    TranscodeVideoJob.perform_later(self)
  end
```

- [ ] **Step 4: Remove the `pending` from Task 9's replacement example**

In `spec/jobs/transcode_video_job_spec.rb`, delete the `pending "needs Task 10 upload hook"` line.

- [ ] **Step 5: Run to verify it passes**

Run: `bundle exec rspec spec/models/media_file_spec.rb spec/jobs/transcode_video_job_spec.rb`
Expected: 0 failures, 0 pending

- [ ] **Step 6: Run the suite**

Run: `bundle exec rspec`
Expected: 0 failures

- [ ] **Step 7: Commit**

```bash
git add app/models/media_file.rb spec/models/media_file_spec.rb spec/jobs/transcode_video_job_spec.rb
git commit -m "Enqueue transcoding when a video is uploaded or replaced (phase 5)"
```

---

### Task 11: `RequeueStuckTranscodesJob` and recurring schedule

**Files:**
- Create: `app/jobs/requeue_stuck_transcodes_job.rb`
- Modify: `config/recurring.yml`
- Test: `spec/jobs/requeue_stuck_transcodes_job_spec.rb`

**Interfaces:**
- Produces: `RequeueStuckTranscodesJob.perform_now`; constants `MAX_ATTEMPTS = 5`, `DURATION_FACTOR = 4`, `PADDING = 30.minutes`, `WITHOUT_DURATION = 2.hours`; `.stuck_after(media_file) → ActiveSupport::Duration`.

Only started transcodes (`transcode_attempts > 0`) are considered. A job that is still waiting in the queue is safe in the Solid Queue database, and re-enqueueing it would only create duplicates. A re-enqueued record is touched so the next sweep waits a full threshold again.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe RequeueStuckTranscodesJob, type: :job do
  include ActiveJob::TestHelper

  def processing_file(attempts:, duration: nil, idle_for:)
    media_file = MediaFile.create!
    media_file.update_columns(status: "processing", transcode_attempts: attempts, duration:,
                              updated_at: idle_for.ago)
    media_file
  end

  let(:duration) { 60.0 }
  let(:threshold) { (duration * described_class::DURATION_FACTOR).seconds + described_class::PADDING }

  it "re-enqueues a started transcode idle past 4 × duration + 30 min" do
    media_file = processing_file(attempts: 1, duration:, idle_for: threshold + 1.minute)

    expect { described_class.perform_now }.to have_enqueued_job(TranscodeVideoJob).with(media_file)
    expect(media_file.reload.updated_at).to be > 1.minute.ago
  end

  it "leaves one still within its threshold alone" do
    processing_file(attempts: 1, duration:, idle_for: threshold - 1.minute)

    expect { described_class.perform_now }.not_to have_enqueued_job(TranscodeVideoJob)
  end

  it "uses WITHOUT_DURATION when the duration is unknown" do
    processing_file(attempts: 1, idle_for: described_class::WITHOUT_DURATION + 1.minute)
    processing_file(attempts: 1, idle_for: described_class::WITHOUT_DURATION - 1.minute)

    expect { described_class.perform_now }.to have_enqueued_job(TranscodeVideoJob).exactly(:once)
  end

  it "ignores transcodes that never started (still queued)" do
    processing_file(attempts: 0, idle_for: described_class::WITHOUT_DURATION * 10)

    expect { described_class.perform_now }.not_to have_enqueued_job(TranscodeVideoJob)
  end

  it "marks a file failed once MAX_ATTEMPTS is reached" do
    media_file = processing_file(attempts: described_class::MAX_ATTEMPTS, duration:, idle_for: threshold + 1.minute)

    expect { described_class.perform_now }.not_to have_enqueued_job(TranscodeVideoJob)
    expect(media_file.reload).to be_failed
    expect(media_file.failure_reason).to include(described_class::MAX_ATTEMPTS.to_s)
  end

  it "ignores ready and failed files" do
    processing_file(attempts: 1, idle_for: described_class::WITHOUT_DURATION * 10).update_columns(status: "ready")

    expect { described_class.perform_now }.not_to have_enqueued_job(TranscodeVideoJob)
  end
end
```

- [ ] **Step 2: Run to verify it fails**

Run: `bundle exec rspec spec/jobs/requeue_stuck_transcodes_job_spec.rb`
Expected: FAIL with `uninitialized constant RequeueStuckTranscodesJob`

- [ ] **Step 3: Implement**

```ruby
# frozen_string_literal: true

# Recovers transcodes lost to a crashed worker (killed, out of memory). Solid
# Queue marks those jobs failed outside retry_on, so nothing else would ever
# run them again. Runs every 15 minutes (config/recurring.yml).
class RequeueStuckTranscodesJob < ApplicationJob
  MAX_ATTEMPTS = 5
  DURATION_FACTOR = 4
  PADDING = 30.minutes
  WITHOUT_DURATION = 2.hours

  def self.stuck_after(media_file)
    return WITHOUT_DURATION if media_file.duration.blank?

    (media_file.duration * DURATION_FACTOR).seconds + PADDING
  end

  def perform
    MediaFile.processing.where("transcode_attempts > 0").find_each do |media_file|
      next if media_file.updated_at > self.class.stuck_after(media_file).ago

      if media_file.transcode_attempts >= MAX_ATTEMPTS
        media_file.mark_failed!("Gave up after #{MAX_ATTEMPTS} attempts")
      else
        media_file.touch
        TranscodeVideoJob.perform_later(media_file)
      end
    end
  end
end
```

- [ ] **Step 4: Run to verify it passes**

Run: `bundle exec rspec spec/jobs/requeue_stuck_transcodes_job_spec.rb`
Expected: 6 examples, 0 failures

- [ ] **Step 5: Schedule it**

In `config/recurring.yml`, add a `development:` section and extend `production:`:

```yaml
development:
  requeue_stuck_transcodes:
    class: RequeueStuckTranscodesJob
    schedule: every 15 minutes

production:
  clear_solid_queue_finished_jobs:
    command: "SolidQueue::Job.clear_finished_in_batches(sleep_between_batches: 0.3)"
    schedule: every hour at minute 12
  requeue_stuck_transcodes:
    class: RequeueStuckTranscodesJob
    schedule: every 15 minutes
```

Run: `ruby -ryaml -e 'y = YAML.load_file("config/recurring.yml"); puts %w[development production].map { |e| y.dig(e, "requeue_stuck_transcodes", "schedule") }'`
Expected: two lines of `every 15 minutes`

- [ ] **Step 6: Commit**

```bash
git add app/jobs/requeue_stuck_transcodes_job.rb config/recurring.yml spec/jobs/requeue_stuck_transcodes_job_spec.rb
git commit -m "Add RequeueStuckTranscodesJob every 15 minutes (phase 5)"
```

---

### Task 12: Player (hls.js) and media partial

**Files:**
- Modify: `config/importmap.rb` (via `bin/importmap pin`)
- Create: `vendor/javascript/hls.js` (downloaded by the pin command)
- Create: `app/javascript/controllers/hls_player_controller.js`
- Create: `app/views/media_files/_media.html.erb`
- Modify: `app/components/current_user_component.html.erb`
- Test: `spec/components/current_user_component_spec.rb`

**Interfaces:**
- Consumes: `MediaFile#video?`, `#processing?`, `#ready?`, `#failed?`, `#playback_url`, `#poster`, `#failure_reason`, `#blurhash`.
- Produces: the partial `media_files/_media` (local: `media_file`) and the Stimulus controller `hls-player` (value `src`).

Today the component calls `file.variant(:small)` on any attachment, which raises for videos. The partial fixes that by only building variants for images.

- [ ] **Step 1: Write the failing component specs**

Append to `spec/components/current_user_component_spec.rb`, inside the top-level `describe`:

```ruby
  context "with a video" do
    let(:user) { User.create!(email: "video@example.com", password: "password123", confirmed_at: Time.current) }
    let!(:media_file) do
      MediaFile.create!(user:, file: { io: File.open(VideoClips.path(:short)), filename: "c.mp4", content_type: "video/mp4" })
    end

    it "shows Processing… while transcoding" do
      render_inline(described_class.new(current_user: user))

      expect(page).to have_text("Processing…")
      expect(page).to have_no_css("video")
    end

    it "renders the hls.js player with the playback URL when ready" do
      media_file.update_columns(status: "ready", hls_key: "media/#{media_file.id}/hls/attempt-1/master.m3u8")

      render_inline(described_class.new(current_user: user))

      expect(page).to have_css(
        "video[data-controller='hls-player'][data-hls-player-src-value='#{media_file.reload.playback_url}']"
      )
    end

    it "explains a failure" do
      media_file.update_columns(status: "failed", failure_reason: "no video stream")

      render_inline(described_class.new(current_user: user))

      expect(page).to have_text("This video couldn't be processed.")
      expect(page).to have_text("no video stream")
    end
  end
```

- [ ] **Step 2: Run to verify it fails**

Run: `bundle exec rspec spec/components/current_user_component_spec.rb`
Expected: FAIL (`ActiveStorage::InvariableError` from `variant(:small)` on a video, or missing text)

- [ ] **Step 3: Pin hls.js**

Run: `bin/importmap pin hls.js`
Expected: `Pinning "hls.js" to vendor/javascript/hls.js via download from https://ga.jspm.io/npm:hls.js@<version>/dist/hls.mjs`. `config/importmap.rb` gains `pin "hls.js" # @<version>`.

- [ ] **Step 4: Stimulus controller**

`app/javascript/controllers/hls_player_controller.js`:

```javascript
import { Controller } from "@hotwired/stimulus"
import Hls from "hls.js"

// Plays an HLS master playlist. hls.js (Media Source Extensions) where
// supported, since it handles quality switching itself; otherwise the
// browser's native HLS (Safari/iOS).
export default class extends Controller {
  static values = { src: String }

  connect() {
    if (Hls.isSupported()) {
      this.hls = new Hls()
      this.hls.loadSource(this.srcValue)
      this.hls.attachMedia(this.element)
    } else if (this.element.canPlayType("application/vnd.apple.mpegurl")) {
      this.element.src = this.srcValue
    }
  }

  disconnect() {
    this.hls?.destroy()
    this.hls = null
  }
}
```

(`eagerLoadControllersFrom` in `controllers/index.js` registers it as `hls-player`.)

- [ ] **Step 5: Partial**

`app/views/media_files/_media.html.erb`:

```erb
<%# Renders an attached media file by kind and state. Videos: the player once
    ready, the poster plus "Processing…" while transcoding, a message if it
    failed. data-blurhash carries the placeholder for a client-side decoder. %>
<% if media_file.file.attached? %>
  <% if media_file.video? %>
    <% if media_file.ready? && media_file.playback_url %>
      <%= tag.video controls: true, playsinline: true, preload: "metadata",
            poster: (url_for(media_file.poster) if media_file.poster.attached?),
            data: { controller: "hls-player", hls_player_src_value: media_file.playback_url, blurhash: media_file.blurhash } %>
    <% elsif media_file.failed? %>
      <p class="media-failed">This video couldn't be processed.</p>
      <p class="media-failure-reason"><%= media_file.failure_reason %></p>
    <% else %>
      <%= image_tag media_file.poster, data: { blurhash: media_file.blurhash } if media_file.poster.attached? %>
      <p class="media-processing">Processing…</p>
    <% end %>
  <% elsif MediaFile::IMAGE_MIME_TYPES.include?(media_file.file.blob.content_type) %>
    <%= image_tag media_file.file.variant(:small), data: { blurhash: media_file.blurhash } %>
  <% end %>
<% end %>
```

- [ ] **Step 6: Use it from the component**

In `app/components/current_user_component.html.erb`, replace the two-line comment and the `image_tag …` line with:

```erb
  <%= render "media_files/media", media_file: @media_file %>
```

- [ ] **Step 7: Run to verify it passes**

Run: `bundle exec rspec spec/components/current_user_component_spec.rb`
Expected: 0 failures

- [ ] **Step 8: Run the suite and linters**

Run: `bundle exec rspec && bin/rubocop && bin/brakeman -q --no-pager`
Expected: 0 failures, no offenses, no new warnings

- [ ] **Step 9: Commit**

```bash
git add config/importmap.rb vendor/javascript/hls.js app/javascript/controllers/hls_player_controller.js app/views/media_files/_media.html.erb app/components/current_user_component.html.erb spec/components/current_user_component_spec.rb
git commit -m "Add hls.js player and media partial (phase 5)"
```

---

### Task 13: Manual end-to-end check (Tears of Steel)

No code. This confirms the whole flow in a browser against real storage. Record the results in the final report.

- [ ] **Step 1: Start everything**

```bash
docker compose up -d
bin/rails db:prepare
bin/jobs            # terminal 1: Solid Queue (default + transcode workers, recurring)
bin/dev             # terminal 2: the app on http://localhost:3000
```

- [ ] **Step 2: Upload**

Sign in, then upload `~/Downloads/ffmpeg/tears_of_steel/tears_of_steel_720p.mov` (`video/quicktime`) with the header form.
Expected: the page shows "Processing…". The `bin/jobs` log shows `TranscodeVideoJob` on `transcode`.

- [ ] **Step 3: Watch it finish**

Run: `bin/rails runner 'm = MediaFile.order(:id).last; p m.slice(:status, :transcode_attempts, :duration, :hls_key)'` until the status is `ready`. A 12-minute film takes roughly 2–8 minutes depending on the encoder.
Expected: `status: "ready"`, `transcode_attempts: 1`, duration ≈ 734 s, and `hls_key` ends in `attempt-1/master.m3u8`. Because the source is 720p, only a 720p rendition is produced (no upscaling).

- [ ] **Step 4: Play**

Reload http://localhost:3000.
Expected: the poster is shown and the video plays. In DevTools → Network: `master.m3u8`, `stream_720p/index.m3u8` and `.ts` segments load with status 200 from `localhost:9000`, with no CORS errors in the console.

- [ ] **Step 5: Crash recovery (optional but recommended)**

Upload the film again. While it is transcoding, `kill -9` the transcode worker process (find it with `ps aux | grep solid-queue-worker`). Then:

```bash
bin/rails runner 'm = MediaFile.order(:id).last; m.update_columns(updated_at: 3.hours.ago); RequeueStuckTranscodesJob.perform_now'
```
Expected: once `bin/jobs` is running again, the video is re-transcoded as `attempt-2` and ends up `ready`. The `attempt-1` folder is deleted.

- [ ] **Step 6: Report**

Report the results of steps 2–5 to the user, including the transcode wall-clock time and the encoder chosen (`bin/rails runner 'p Video::EncoderSelector.call'`).
