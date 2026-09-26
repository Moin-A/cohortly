# Phase 5: Video transcoding to HLS

Date: 2026-09-26
Status: superseded by 2026-09-26-chunked-transcoding-design.md (chunked design for 20,000 uploads/day)

## Goal

When a user uploads a video, Cohortly transcodes it in the background into adaptive
HLS (1080p + 720p) and plays it in the browser with automatic quality switching.
Transcoding runs in Rails background jobs using ffmpeg, and scales by adding worker
machines.

Success: upload a video → the page shows "Processing…" → when the job finishes the
page plays it with hls.js, and the quality switches with network speed. Failures are
retried automatically and end in a visible "failed" state if they can't recover.

## Scope

In scope:

- Video uploads: transcode to HLS with two renditions, 6-second segments.
- A processing status on `media_files` (processing / ready / failed).
- A poster frame per video, run through the existing image pipeline (blurhash,
  dimensions, background color).
- Retries, failure handling, and a recurring job that recovers stuck transcodes.
- RustFS (S3-compatible, Apache 2.0) for local development, S3 in production, shared by all workers.
- An hls.js player for ready videos.

Out of scope (later phases):

- Captions / transcription (the ffmpeg `whisper` filter, already verified locally).
- Animated GIF → MP4 and audio → MP3. (Note: the current image pipeline converts GIFs
  to a still JPEG. That existing behaviour is unchanged by this phase.)
- Piecewise transcoding (splitting one video across workers).
- Private/signed playback.
- A "retry" button in the UI (manual retries go through Mission Control or the console).

## Decisions

| Area | Decision |
|---|---|
| Where transcoding runs | Rails, Solid Queue job, dedicated `transcode` queue |
| Transcode shape | One whole-file ffmpeg pass per attempt |
| Output | H.264 1080p (5000 kbps) + 720p (2800 kbps), AAC stereo 128 kbps, HLS VOD, 6 s segments |
| Encoder | Hardware when present (`h264_videotoolbox`, `h264_nvenc`), else `libx264` |
| Audio | Always downmixed to stereo (`-ac 2`); browsers' MSE rejects 5.1 AAC |
| Original file | Kept in storage (Active Storage attachment); required for retries |
| Scaling | More worker processes/machines; each runs one ffmpeg at a time |
| Storage | RustFS locally (Docker; MinIO community images are no longer published), S3 in production, via Active Storage's S3 service |
| HLS delivery | Served straight from the bucket (public read on HLS prefixes only) |

## Architecture

### Components

Each unit has one job and can be tested on its own.

1. **`MediaFile` (model)** — new columns: `status` (string: `processing`, `ready`,
   `failed`; default `ready`, so existing rows and images are `ready` and videos are
   set to `processing` on create), `hls_key` (path of the published
   `master.m3u8`), `duration` (float, seconds), `transcode_attempts` (integer,
   default 0), `failure_reason` (text). New `has_one_attached :poster`.
   An `after_create_commit` hook enqueues `TranscodeVideoJob` for videos.
   Video uploads skip the synchronous image pipeline (already true: it only runs for
   image content types).

2. **`Video::Probe`** — runs `ffprobe` on a local file and returns duration, width,
   height and whether it has video and audio streams. Raises `Video::InvalidInput`
   when ffprobe can't read the file or there is no video stream.

3. **`Video::EncoderSelector`** — asks the local ffmpeg which encoders it supports
   (`ffmpeg -encoders`), once per process, and picks `h264_videotoolbox`, then
   `h264_nvenc`, then `libx264`. Overridable with `ENV["VIDEO_ENCODER"]`.

4. **`Video::HlsCommand`** — builds the ffmpeg argument array (no shell string). Pure
   function of: input path, output dir, encoder, source dimensions. Mirrors the command
   verified locally:
   - hardware decoding to match the encoder (`-hwaccel videotoolbox` or
     `-hwaccel cuda`; none for `libx264`). In the local benchmarks, adding hardware
     decoding raised speed from about 2.3× to about 3–6× real time.
   - `split` into one branch per rendition; renditions are chosen by the source's short side (1080, 720), so portrait video scales by width and landscape by height
   - `-force_key_frames "expr:gte(t,n_forced*6)"`
   - `-c:a aac -ac 2 -b:a 128k`
   - `-f hls -hls_time 6 -hls_playlist_type vod -master_pl_name master.m3u8
     -hls_segment_filename "stream_%v/seg_%03d.ts"
     -var_stream_map "v:0,a:0,name:1080p v:1,a:1,name:720p"`
   - Sources smaller than 1080p are not upscaled: the 1080p rendition is dropped and
     only 720p is produced (or the source resolution if below 720p).
   - Sources with no audio omit the audio maps.

5. **`Video::Transcoder`** — given a local source file and an empty output directory:
   probes, selects the encoder, runs the command with `Open3`, enforces a timeout
   (default: 4 × duration + 10 minutes, then the ffmpeg process is killed), and
   raises `Video::TranscodeError` (with the last lines of ffmpeg's stderr) on a
   non-zero exit. Returns `{ duration:, width:, height: }`.

6. **`Video::PosterExtractor`** — grabs one frame at 10% of the duration (or 1 s for
   very short videos) as JPEG bytes.

7. **`Video::HlsPublisher`** — uploads the output directory to storage under a key
   prefix, with correct content types (`application/vnd.apple.mpegurl` for `.m3u8`,
   `video/mp2t` for `.ts`), segments first and playlists last. Also deletes a prefix
   (for cleaning up old attempts). Uses the Active Storage service
   (`ActiveStorage::Blob.service`), so the test Disk service works in tests.

8. **`TranscodeVideoJob`** — see "Job flow".

9. **`RequeueStuckTranscodesJob`** — recurring, every 15 minutes. See "Failure
   handling".

### Storage layout

```
media/<media_file_id>/hls/attempt-<n>/master.m3u8
media/<media_file_id>/hls/attempt-<n>/stream_1080p/index.m3u8
media/<media_file_id>/hls/attempt-<n>/stream_1080p/seg_000.ts …
media/<media_file_id>/hls/attempt-<n>/stream_720p/…
```

Originals and posters stay as regular Active Storage blobs (private). Only
`media/*/hls/*` is publicly readable. `hls_key` points at the published attempt's
`master.m3u8`; the playback URL is `HLS_BASE_URL + hls_key`
(dev: `http://localhost:9000/cohortly/`, prod: the bucket or CDN URL).

### Job flow (`TranscodeVideoJob#perform(media_file)`)

1. Increment `transcode_attempts`; attempt `n` = new value.
2. Storage check: write and delete a tiny object under `media/<id>/hls/`. If storage is
   unreachable, raise `Video::StorageUnavailable` so the job retries later, before any
   transcoding.
3. Download the original to a temp directory (`file.open`).
4. `Video::Transcoder` into `<tmp>/out`.
5. `Video::PosterExtractor` → attach as `poster` → run the existing
   `MediaProcessing` image pipeline on the poster bytes to set `blurhash`, `width`,
   `height`, `background_color`.
6. `Video::HlsPublisher` uploads `<tmp>/out` to `media/<id>/hls/attempt-<n>/`.
7. In one update: `status: "ready"`, `hls_key`, `duration`, `failure_reason: nil`.
8. Delete other `attempt-*` prefixes for this media file.
9. Temp directory removed in an `ensure`.

The job is safe to run twice: each run writes to a new attempt folder and only the
final update makes a folder visible.

## Failure handling

| Failure | Handling |
|---|---|
| ffmpeg exits non-zero, timeout, upload error, storage down | `retry_on Video::TranscodeError, Video::StorageUnavailable, attempts: 3, wait: :polynomially_longer`; after the last attempt: `status: "failed"`, `failure_reason` set |
| Unreadable or non-video file | `discard_on Video::InvalidInput` → `status: "failed"` immediately |
| Graceful worker shutdown (deploy) | Solid Queue releases the job back to the queue; the ffmpeg child is killed |
| Worker crash (killed, out of memory) | Solid Queue marks the job failed (`ProcessExitError` / `ProcessPrunedError`), outside `retry_on`. `RequeueStuckTranscodesJob` finds videos `processing` for longer than 4 × duration + 30 min (or 2 h if duration unknown) and re-enqueues them while `transcode_attempts < 5`, otherwise marks them failed |
| S3 hiccups during upload | Absorbed by the AWS SDK's own retries |

No circuit breaker in this phase. During a storage outage the `transcode` queue can be
paused (`SolidQueue::Queue#pause`, or Mission Control).

## Configuration

- `config/queue.yml`: a worker for `[transcode]` with `threads: 1`, separate from the
  default queue.
- `config/recurring.yml`: `RequeueStuckTranscodesJob` every 15 minutes.
- `config/storage.yml`: `rustfs` service (S3 service with `endpoint`,
  `force_path_style: true`) for development; `amazon` for production.
- New gem: `aws-sdk-s3`.
- `docker-compose.yml` (development): RustFS; a rake task (`dev_storage:setup`, S3 API via aws-sdk-s3) that
  creates the `cohortly` bucket, sets public read on `media/*/hls/*`, and sets CORS
  allowing `GET` from `http://localhost:3000` (hls.js fetches segments with XHR, so the
  bucket must allow the app's origin).
- `.env` (development): `S3_ACCESS_KEY`, `S3_SECRET_KEY`, `HLS_BASE_URL`.
- The Solid Queue database is SQLite, so workers scale as processes on the app's machine only; multi-machine workers need PostgreSQL/MySQL (later phase).
- Validation: raise the video size cap from 99 MB to **2 GB** (`MediaFile::VIDEO_SIZE_LIMIT`);
  the audio cap stays 99 MB.

## Player

`media_files` views render, for videos:

- `processing`: the poster/blurhash if present, and "Processing…".
- `ready`: `<video>` + hls.js (pinned via importmap) with the playback URL; Safari uses
  native HLS. Same player logic as the local test page.
- `failed`: "This video couldn't be processed." plus `failure_reason` for the owner.

## Testing

TDD, following Phases 1–4. Test videos are generated with ffmpeg (`testsrc` + `sine`,
a few seconds long) in the test setup, including a 5.1-audio variant, a no-audio
variant, and a sub-720p variant. No large fixtures in the repo.

- `Video::HlsCommand`: argument arrays for each encoder, no-audio input, low-resolution
  input (no upscaling).
- `Video::EncoderSelector`: preference order and the env override (encoder list stubbed).
- `Video::Probe`: real probe of generated files; `InvalidInput` for a text file.
- `Video::Transcoder`: real transcode of a 3-second clip with `libx264`: master
  playlist lists both renditions, segments exist, audio is stereo. Non-zero exit raises
  `TranscodeError`.
- `Video::HlsPublisher`: uploads to the test Disk service; playlists uploaded last;
  content types set; prefix deletion.
- `TranscodeVideoJob`: happy path sets `ready`, `hls_key`, `duration`, poster metadata;
  `InvalidInput` discards and marks failed; exhausting retries marks failed; attempt
  folders and cleanup of old attempts.
- `RequeueStuckTranscodesJob`: re-enqueues stuck videos, respects the attempt cap.
- `MediaFile`: video upload enqueues the job and starts `processing`; images start
  `ready`.
- Request spec: ready video page includes the player with the playback URL.

## Defaults chosen for you to confirm

1. RustFS in Docker for local development (MinIO images unavailable).
2. Video size cap raised to 2 GB.
3. HLS served publicly from the bucket (originals stay private).
4. Poster frame taken at 10% of the duration.
