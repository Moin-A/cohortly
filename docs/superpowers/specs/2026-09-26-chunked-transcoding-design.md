# Phase 5 (revised): Chunked video transcoding at scale

Date: 2026-09-26
Status: draft for review
Supersedes: `2026-09-26-video-transcoding-design.md` (whole-file design) and its plan
`docs/superpowers/plans/2026-09-26-video-transcoding.md`. Those remain for history; do not
implement them.

## Goal

Cohortly's client uploads long-form video (lectures, webinars, recordings) at production
volume. Every upload becomes adaptive HLS (1080p + 720p) that signed-in users can watch
**within minutes of upload, regardless of length**. Transcoding is split into fixed-length
time slices encoded in parallel across an auto-scaled EC2 fleet.

Success: a 90-minute upload is playable in roughly 3–5 minutes when the fleet has spare
capacity; failures in one slice cost one slice, not the whole video; nothing is lost when a
machine disappears.

## Requirements

### Load (from the client)

| | Value |
|---|---|
| Uploads | 20,000 / day |
| Typical length | 30–90 min (assumed average 45 min); some 3 h+ |
| Video per day | ~15,000 hours |
| Peak | assumed 4× the hourly average (to be confirmed with the client) |

### Estimates (to validate with benchmarks)

| | Estimate |
|---|---|
| Slice jobs | ~900,000 / day (60 s slices) → ~10/s average, ~40/s peak |
| CPU encoding (~1.5× real time, both renditions) | ~10,000 worker-hours/day → ~420 concurrent encodes average, ~1,700 peak |
| GPU encoding (~10×, later) | ~1,500 GPU-hours/day → ~65 average, ~250 peak |
| HLS output | ~52 TB/day (~19 PB/year) |
| Originals | ~30–60 TB/day, held ≤ ~3 days |

### Decisions

| Area | Decision |
|---|---|
| Latency | Playable within minutes regardless of length → chunked parallel encoding |
| Compute | AWS EC2, CPU first (benchmark `c7i` vs `c7g`); GPU (`h264_nvenc`) later if the numbers justify it. No Lambda. |
| Jobs | **Sidekiq on Redis** (ElastiCache for Valkey in prod) for all Active Job work. Solid Queue removed. |
| Source of truth | **PostgreSQL** (RDS in prod; also dev/test). SQLite removed. The queue only delivers work. |
| Access | Signed-in viewers only. Private bucket behind CloudFront; **CloudFront signed cookies** scoped to one video's HLS path |
| Originals | Deleted ~3 days after a *verified* successful transcode. The HLS output is the only long-term copy. |
| HLS retention | Forever, S3 **Intelligent-Tiering** |
| Upload | Browser → S3 **multipart** with per-part presigned URLs; never through Rails. Cap **20 GB**. |
| Output | H.264 1080p (5000k) + 720p (2800k), AAC stereo 128k as a separate audio rendition, HLS VOD, 6 s MPEG-TS segments |
| Slice length | 60 s (config; must be a multiple of the 6 s segment length) |

Carried over unchanged from the whole-file spec: display-rotation handling, never
upscaling (renditions by short side), odd-size handling (even dimensions), stereo downmix,
no-audio sources, poster + blurhash/dimensions/background color through the existing image
pipeline, statuses shown to the user (processing / ready / failed).

### Out of scope

DRM and segment encryption, captions/transcription, AV1/HEVC/4K, live streaming, per-title
encoding ladders, a UI retry button.

## Delivery in three parts

Each part has its own implementation plan and ships working software.

| Part | Contents | Runs |
|---|---|---|
| **5a. Chunked pipeline** | PostgreSQL + Sidekiq/Redis migration; `Video::` units; plan → slices + audio → assemble → verify; sweeper; model status | Locally (Docker: Postgres, Redis, RustFS). Source file can arrive via the existing form for now. |
| **5b. Upload + playback** | Multipart direct upload (Uppy), 20 GB cap, CloudFront signed cookies, hls.js player, cookie refresh | Locally with a dev signer; CloudFront in prod |
| **5c. AWS production** | Worker Auto Scaling group, spot-interruption watcher, CloudWatch metrics + alarms, S3 lifecycle rules, Intelligent-Tiering, Sidekiq Web | AWS |

## Architecture

### Processes

```
EC2 app instances:     Puma (web)          Sidekiq -q default -q maintenance   (light jobs)
EC2 worker instances:  Sidekiq -q transcode_priority,2 -q transcode,1  (concurrency = K)
                          └─ each thread runs one job → spawns one ffmpeg (-threads T)
Shared:                RDS PostgreSQL · ElastiCache (Redis/Valkey) · S3 · CloudFront
```

One Sidekiq process per worker instance. Threads are cheap here: the job waits on an
ffmpeg child process, so Ruby's GVL is not a bottleneck. `K` (concurrent slices per
instance) and `T` (ffmpeg threads) are config values chosen by benchmark (e.g. 32 vCPUs →
K=4, T=8).

### Data model

```
media_files  (existing; gains)
  status               processing | ready | failed     (default ready; images/audio stay ready)
  source_key           S3 key of the original video (videos bypass Active Storage)
  current_transcode_id
  duration, hls_key, failure_reason
  has_one_attached :poster

transcodes   (one per whole-video attempt)
  media_file_id
  status               planning | encoding | assembling | ready | failed | superseded
  source_key           the input used (original, or a remuxed copy)
  duration, width, height, has_audio, frame_rate
  pieces_total         video slices + (1 if has_audio)
  pieces_done          atomic counter
  output_prefix        media/<media_file_id>/hls/<transcode_id>/
  failure_reason, started_at, finished_at

transcode_chunks  (one per slice)
  transcode_id, index                unique (transcode_id, index)
  kind                 video | audio
  start_seconds, duration_seconds    (audio: 0, full duration)
  status               pending | encoding | done | failed
  attempts, started_at, finished_at, error
  segment_durations    float[]  (filled on done; used by assemble)
```

A slice is a database row, not a file. The job carries only the row's id.

### Flow

```
video stored in S3 (5a: existing form upload; 5b: multipart)
 → media_file.status = processing; StartTranscodeJob(media_file)
 → PlanTranscodeJob(transcode)
      probe (via presigned URL); if not range-seekable → remux (-c copy) to a mezzanine key
      poster at 10% → image pipeline → media_file poster/blurhash/width/height/color
      create N video rows (60 s each; last one shorter) + 1 audio row if has_audio
      enqueue N EncodeChunkJob + 1 EncodeAudioJob; status → encoding
 → EncodeChunkJob(chunk_id)      [many in parallel, any instance]
      exit early unless transcode.encoding? and chunk not done
      ffmpeg reads ONLY its time range from S3, encodes both renditions, writes segments
      upload segments; complete_piece!(chunk)
 → EncodeAudioJob(chunk_id)      [once per video]
      whole-file AAC stereo 128k → audio segments; complete_piece!(chunk)
 → last completer enqueues AssembleTranscodeJob(transcode)
 → AssembleTranscodeJob
      write playlists from segment_durations; verify; mark ready; tag original for deletion;
      enqueue cleanup of superseded transcodes' output
```

### Fan-in (exactly once)

`Transcode#complete_piece!(chunk, segment_durations)` in one transaction:

```sql
UPDATE transcode_chunks SET status='done', segment_durations=$d, finished_at=now()
 WHERE id=$chunk AND status <> 'done';                       -- 0 rows on a duplicate run
-- only if the row above changed:
UPDATE transcodes SET pieces_done = pieces_done + 1
 WHERE id=$t RETURNING pieces_done, pieces_total;
```

If `pieces_done == pieces_total`, set status `assembling` and enqueue
`AssembleTranscodeJob` **after commit**. PostgreSQL row locking guarantees exactly one
completer sees the final count; a slice that runs twice counts once.

### Encoding a slice (verified by prototype)

A slice is cut and encoded by one ffmpeg run reading the original over HTTP with range
requests (only that slice's bytes, plus the container index):

```
ffmpeg -ss <start> -t <duration> -i <presigned source URL>
  -an
  -filter_complex "[0:v]split=2[s0][s1];[s0]scale=…[v0];[s1]scale=…[v1]"
  -map [v0] -map [v1] -c:v <encoder> -b:v:0 5000k -b:v:1 2800k -pix_fmt yuv420p
  -force_key_frames "expr:gte(t,n_forced*6)"
  -output_ts_offset <start>                       # continuous timestamps across slices
  -f hls -hls_time 6 -hls_playlist_type vod
  -start_number <start / 6>                       # globally numbered segments
  -hls_segment_filename <dir>/stream_%v/seg_%05d.ts
  -var_stream_map "v:0,name:1080p v:1,name:720p" <dir>/stream_%v/index.m3u8
```

- Input seeking (`-ss` before `-i`) with re-encoding is frame-accurate.
- The per-slice playlists are read for their segment durations and then discarded; they are
  not uploaded.
- Prototype (30 s source, 12 s slices + separate audio): 900 source frames → 900 frames in
  the joined playlist, no timestamp gaps, audio/video durations within 0.1 s.
- Audio is encoded **once for the whole file** (`-vn -c:a aac -ac 2 -b:a 128k`, HLS
  segments) because encoding AAC per slice produces clicks and gaps at boundaries.
- Renditions and scaling come from `Video::HlsCommand`'s rendition logic (short side,
  no upscaling, even sizes); hardware decode flags match the encoder.

### Playlists

```
media/<id>/hls/<transcode_id>/master.m3u8
  #EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="aud",NAME="default",DEFAULT=YES,AUTOSELECT=YES,URI="audio/index.m3u8"
  #EXT-X-STREAM-INF:BANDWIDTH=…,RESOLUTION=1920x1080,CODECS="avc1.640028,mp4a.40.2",AUDIO="aud"
  stream_1080p/index.m3u8
  #EXT-X-STREAM-INF:… 720p …
media/<id>/hls/<transcode_id>/stream_1080p/index.m3u8, seg_00000.ts …
media/<id>/hls/<transcode_id>/stream_720p/…
media/<id>/hls/<transcode_id>/audio/index.m3u8, seg_00000.ts …
```

No-audio sources omit the `#EXT-X-MEDIA` line and the `AUDIO` attribute. Playlists are
uploaded last (master last of all).

### Verification before `ready`

- Each video rendition's segment count equals the sum over slices; total video duration
  within 0.5 s of the probed duration.
- Audio playlist duration within 0.5 s of the video duration (when audio exists).
- All playlists exist in storage.
Failure → transcode `failed` with the reason; the original is **not** tagged for deletion.

## Failure handling

| Failure | Handling |
|---|---|
| ffmpeg error / timeout in a slice | Sidekiq retry, 3 attempts with backoff. Exhausted → chunk `failed` → transcode and media file `failed`; other slices exit early when they see it |
| Invalid input (not a video, no duration) | Fails in planning immediately, no retries |
| Storage errors | Retried like ffmpeg errors (the AWS SDK also retries internally) |
| Job lost (instance killed, Redis failover) | **Sweeper** (every 5 min): chunks `encoding` past `started_at + 10 × duration + 5 min`, or `pending` older than 15 min, are re-enqueued; attempts > 5 → failed. Transcodes stuck in `planning`/`assembling` are re-enqueued the same way |
| Spot interruption (2-minute notice) | Watcher on each instance quiets Sidekiq, then stops it within ~90 s; in-progress jobs are pushed back to Redis |
| Replaced upload | New transcode row; old one `superseded`; its jobs exit early; its output prefix is deleted by a cleanup job |
| Duplicate job delivery | Deterministic output keys + guarded fan-in update make re-runs harmless |

Timeouts: a slice's ffmpeg is killed after `10 × slice duration + 2 min`; audio after
`duration + 10 min`.

## Scaling and fairness

- Worker instances scale on a custom CloudWatch metric, *transcode backlog per instance*
  (queue sizes ÷ instances), published every minute by a scheduled job.
- Slices of videos shorter than 10 minutes go to `transcode_priority` (weight 2) so long
  uploads cannot starve short ones.
- Sidekiq's own dashboard (admin-only) plus alarms on queue latency > 5 min and on the
  failed-transcode count.

## Storage

- Originals: `uploads/<media_file_id>/<uuid>/<filename>` (5b); remuxed copies under
  `uploads/<media_file_id>/<uuid>/mezzanine.<ext>`.
- After verification the original (and mezzanine) get the S3 tag `transcoded=true`. An S3
  lifecycle rule expires tagged objects 3 days after creation. Untagged (failed) originals
  are kept for investigation. Lifecycle also aborts incomplete multipart uploads after 1 day.
- HLS output uploaded with storage class `INTELLIGENT_TIERING`.
- `Video::Storage` wraps the S3 client (upload with content type and storage class, delete
  prefix, presigned GET, tag). In dev/test it points at RustFS.

## Playback and upload (5b)

- Upload: Uppy `@uppy/aws-s3` multipart. Rails endpoints: create (validates declared
  size ≤ 20 GB and content type), sign part (on demand, short expiry), complete
  (`HeadObject` re-checks size, creates/updates the media file with `source_key`, starts
  the transcode), abort.
- Playback: Rails authorizes the viewer, then sets CloudFront signed cookies
  (custom policy on `https://media.<domain>/media/<id>/hls/*`, 1 h). The player
  refreshes them every ~50 min. hls.js uses `withCredentials`. CloudFront uses Origin
  Access Control to a private bucket and CORS for the app origin with credentials.
- Dev: a `Playback::Signer` interface with a dev implementation (no cookies; bucket
  readable locally).

## Local development and testing

- Docker Compose: PostgreSQL, Redis, RustFS (S3-compatible).
- Sidekiq in tests: Active Job `:test` adapter for enqueue assertions; inline execution for
  the end-to-end spec.
- Unit specs: rendition logic, slice command builder, planner (slice boundaries incl. a
  short last slice and multiples of 6 s), fan-in, playlist writer, verifier, sweeper.
- Concurrency spec: many threads complete pieces at once; assemble is enqueued exactly
  once.
- End-to-end spec: a generated 2-minute clip with 30 s slices, run through plan → slices →
  audio → assemble against RustFS or the test storage; assert frame count equals the
  source, no timestamp gaps, audio/video durations match.
- Review-focus inputs from the earlier spec carry over: rotated portrait, no audio, odd
  sub-720, spoofed non-video, very short clip (shorter than one slice).

## Risks and open questions

- Estimates assume a 45-minute average and 4× peak; confirm with the client.
- Viewing volume is unknown; CloudFront egress may exceed encoding cost.
- RustFS's multipart, tagging and range-request support must be verified in 5a's setup
  task (range reads are essential).
- Encoding speed per instance type is estimated; 5c starts with a benchmark.
