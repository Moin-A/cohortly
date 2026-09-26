# Chunked Transcoding Pipeline (Part 5a) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** An uploaded video is cut into fixed-length time slices that encode in parallel as Sidekiq jobs, and the pieces are joined into one verified HLS stream in S3-compatible storage. Everything runs locally.

**Architecture:** PostgreSQL holds the truth: a `transcodes` row per attempt and a `transcode_chunks` row per slice. Sidekiq (on Redis) only delivers work. `PlanTranscodeJob` probes the source over a presigned URL (remuxing unindexed containers first), grabs the poster and writes the slice rows. `EncodeChunkJob` runs one ffmpeg per slice that reads only its time range and encodes both renditions. `EncodeAudioJob` encodes the whole audio track once. The last piece to finish (an atomic counter) enqueues `AssembleTranscodeJob`, which writes the playlists, verifies them and marks the video ready. A sweeper re-enqueues lost work.

**Tech Stack:** Rails 8.1, Ruby 3.4, PostgreSQL 17, Redis 8, Sidekiq 8.1 + sidekiq-cron 2.4, aws-sdk-s3, RustFS (S3-compatible, dev/test), ffmpeg/ffprobe 9.x, RSpec.

**Spec:** `docs/superpowers/specs/2026-09-26-chunked-transcoding-design.md` (this plan is **part 5a** only; 5b upload/playback and 5c AWS come later)

## Global Constraints

- Output: H.264 renditions chosen by the source's **short side**, 1080 (5000k) and 720 (2800k), never upscaling. Below 720, one rendition at the short side rounded down to even. AAC stereo 128k as a **separate audio rendition**. HLS VOD, **6-second** MPEG-TS segments named `seg_%05d.ts`.
- Slice length: `Rails.configuration.x.transcode.slice_seconds`, default **60**, and always a multiple of 6.
- Storage layout: originals at `uploads/<media_file_id>/<uuid>/<filename>` (remuxed copy: `…/mezzanine.mkv`). Output at `media/<media_file_id>/hls/<transcode_id>/{master.m3u8, stream_<name>/, audio/}`.
- The database is the source of truth. A job argument is only a record (GlobalID). Every job re-checks state first and exits if its transcode isn't in the stage it expects.
- Retries: `retry_on Video::TranscodeError, Video::StorageUnavailable, attempts: 3, wait: :polynomially_longer`. `Video::InvalidInput` and `Video::VerificationError` fail immediately.
- Sweeper every 5 minutes. An `encoding` chunk is stuck after `10 × slice duration + 5 min`. A `pending` chunk is stuck after `queue latency + 10 min`. Planning/assembling are stuck after 15 min. Give up after 5 attempts.
- ffmpeg is always run with argument arrays (`Open3`), never a shell string.
- Video size cap: **20 GB** (`MediaFile::VIDEO_SIZE_LIMIT`); audio stays 99 MB, images 40 MB.
- Local services come from `docker-compose.yml`: PostgreSQL on **5433**, Redis on **6380**, RustFS on **9000**. This machine already runs Homebrew Postgres on 5432 and Redis on 6379; don't touch those.
- RustFS rejects the `INTELLIGENT_TIERING` storage class, so the HLS storage class is `ENV["HLS_STORAGE_CLASS"]`, unset in dev/test.
- Tests: no magic numbers. Reference constants (e.g. `Video::SEGMENT_SECONDS`, `VideoClips::SIZES`, `SweepStuckTranscodesJob::MAX_ATTEMPTS`).
- Match the existing code style: explanatory comments like `app/models/media_file.rb`, one class per file, `# frozen_string_literal: true`.
- Never commit `.env` and never print its values.
- Commit subjects follow the repo style (`Add … (phase 5a)`). Every commit message ends with these trailer lines:
  ```
  Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
  Claude-Session: https://claude.ai/code/session_01RYGWbWrjf3cSUyhTtfQ2FE
  ```
  The commit commands below show only the subject; add the trailer, e.g. `git commit -m "<subject>" -m "Co-Authored-By: …" -m "Claude-Session: …"`.

## Review Focus

1. **Browser-recorded WebM** (no index, no duration): it must be remuxed and transcoded, not rejected as "no duration". Pinned in Task 3 (Probe with `require_duration: false`), Task 6 (Remuxer), Task 9 (plan remuxes) and Task 14 (end to end).
2. **The same chunk job delivered twice, or many chunks finishing at once**: assemble runs exactly once, and the counter never passes the total. Pinned in Task 8 (a concurrency spec with real threads and duplicate completions).
3. **Upload replaced while transcoding**: the old transcode is superseded, its jobs exit without doing anything, it never marks the file ready, and its output is cleaned up. Pinned in Tasks 9, 10 and 11.
4. **Video length just over a multiple of the slice length** (e.g. 60.02 s): the tiny tail joins the previous slice instead of becoming a zero-segment chunk that fails verification. Pinned in Task 5 (SlicePlan) and Task 10 (the segment-count check).
5. **No audio track**: pieces total equals the video slices only, and the master playlist has no audio group. Pinned in Task 7 (playlists) and Task 9 (plan).

---

## File Structure

| File | Responsibility |
|---|---|
| `docker-compose.yml` | Postgres, Redis, RustFS for dev/test |
| `config/initializers/video.rb` | storage + transcode settings (`config.x.video_storage`, `config.x.transcode`) |
| `config/initializers/sidekiq.rb`, `config/sidekiq.yml`, `config/schedule.yml` | Sidekiq queues and cron |
| `app/services/video.rb` | namespace, segment constants, error classes |
| `app/services/video/storage.rb` | S3 client wrapper (put, upload, presign, list, delete prefix, tag, download) |
| `app/services/video/probe.rb` | ffprobe → `Probe::Result` |
| `app/services/video/encoder_selector.rb` | picks a working H.264 encoder |
| `app/services/video/runner.rb` | runs ffmpeg with a timeout |
| `app/services/video/renditions.rb` | ladder by short side; scale, resolution, codecs |
| `app/services/video/slice_plan.rb` | duration → slices; segment counts |
| `app/services/video/chunk_command.rb` | ffmpeg args for one video slice |
| `app/services/video/audio_command.rb` | ffmpeg args for the whole audio track |
| `app/services/video/poster_extractor.rb` | one JPEG frame |
| `app/services/video/remuxer.rb` | unindexed container → seekable MKV |
| `app/services/video/playlists.rb` | parse durations; build media + master playlists |
| `app/services/video/verifier.rb` | checks the published output before `ready` |
| `app/models/transcode.rb`, `app/models/transcode_chunk.rb` | attempt + slice state, fan-in, failure propagation |
| `app/jobs/*_transcode*_job.rb`, `encode_*_job.rb`, `sweep_stuck_transcodes_job.rb` | pipeline stages |
| `app/views/media_files/_media.html.erb` | status rendering in the header component |
| `spec/support/video_clips.rb`, `spec/support/video_storage.rb` | generated clips; RustFS test bucket |

---

### Task 1: PostgreSQL, Redis and Sidekiq replace SQLite and Solid Queue

**Files:**
- Create: `docker-compose.yml`, `config/sidekiq.yml`, `config/initializers/sidekiq.rb`, `config/schedule.yml`
- Modify: `Gemfile`, `config/database.yml`, `config/environments/development.rb`, `config/environments/production.rb`, `config/environments/test.rb`, `config/puma.rb`, `Dockerfile`, `.env` (local only)
- Delete: `config/queue.yml`, `config/recurring.yml`, `db/queue_schema.rb`, `bin/jobs`

**Interfaces:**
- Produces: Active Job adapter `:sidekiq` (dev/prod), `:test` (test). Queues `transcode_priority`, `transcode`, `default`, `maintenance`. `config/schedule.yml` holds cron entries (sidekiq-cron) and is loaded at Sidekiq startup.

Development data in the SQLite files is not migrated. Development starts from an empty PostgreSQL database.

- [ ] **Step 1: Compose file**

`docker-compose.yml`:

```yaml
# Development/test services. Ports avoid the Homebrew Postgres (5432) and
# Redis (6379) already running on this machine. Keys come from .env.
services:
  postgres:
    image: postgres:17
    ports:
      - "${DB_PORT:-5433}:5432"
    environment:
      POSTGRES_USER: cohortly
      POSTGRES_PASSWORD: cohortly
    volumes:
      - postgres-data:/var/lib/postgresql/data

  redis:
    image: redis:8
    ports:
      - "${REDIS_PORT:-6380}:6379"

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
  postgres-data:
  rustfs-data:
```

- [ ] **Step 2: Local environment values**

Append to `.env` without printing the secret:

```bash
printf '\nDB_PORT=5433\nREDIS_URL=redis://localhost:6380/0\nS3_ACCESS_KEY=cohortly-dev\nS3_SECRET_KEY=%s\n' "$(openssl rand -hex 20)" >> .env
grep -cE '^(DB_PORT|REDIS_URL|S3_ACCESS_KEY|S3_SECRET_KEY)=' .env
```
Expected: `4`

Run: `docker compose up -d && docker compose ps`
Expected: `postgres`, `redis` and `s3` all `running`.

- [ ] **Step 3: Gems**

In `Gemfile`:
- Replace `gem "sqlite3", ">= 2.1"` and its comment with:
  ```ruby
  # Use PostgreSQL as the database for Active Record (row locks drive the transcode fan-in)
  gem "pg", "~> 1.6"
  ```
- Delete the line `gem "solid_queue"`.
- After `gem "solid_cable"`, add:
  ```ruby
  # Background jobs on Redis [https://github.com/sidekiq/sidekiq]
  gem "sidekiq", "~> 8.1"
  # Cron-style recurring jobs for Sidekiq (the transcode sweeper) [https://github.com/sidekiq-cron/sidekiq-cron]
  gem "sidekiq-cron", "~> 2.4"
  ```
- After `gem "blurhash", "~> 0.1"`, add:
  ```ruby
  # S3-compatible storage for video originals and HLS output [https://github.com/aws/aws-sdk-ruby]
  gem "aws-sdk-s3", "~> 1.232", require: false
  ```
- Change the dotenv comment to `# Load local settings and secrets (DB_PORT, S3 keys) from .env [https://github.com/bkeepers/dotenv]`.

Run: `bundle install`
Expected: `Bundle complete!`

- [ ] **Step 4: database.yml**

Replace `config/database.yml` entirely:

```yaml
# PostgreSQL everywhere. Dev/test use docker-compose.yml (port 5433);
# production reads DATABASE_URL.
default: &default
  adapter: postgresql
  encoding: unicode
  max_connections: <%= ENV.fetch("RAILS_MAX_THREADS") { 5 } %>
  host: <%= ENV.fetch("DB_HOST", "localhost") %>
  port: <%= ENV.fetch("DB_PORT", 5433) %>
  username: <%= ENV.fetch("DB_USERNAME", "cohortly") %>
  password: <%= ENV.fetch("DB_PASSWORD", "cohortly") %>

development:
  <<: *default
  database: cohortly_development

test:
  <<: *default
  database: cohortly_test

production:
  primary: &primary_production
    <<: *default
    url: <%= ENV["DATABASE_URL"] %>
    database: cohortly_production
  cache:
    <<: *primary_production
    database: cohortly_production_cache
    migrations_paths: db/cache_migrate
  cable:
    <<: *primary_production
    database: cohortly_production_cable
    migrations_paths: db/cable_migrate
```

- [ ] **Step 5: Remove Solid Queue**

```bash
git rm config/queue.yml config/recurring.yml db/queue_schema.rb bin/jobs
```

In `config/puma.rb`, delete the line `plugin :solid_queue if ENV["SOLID_QUEUE_IN_PUMA"]` and the comment directly above it.

In `config/environments/production.rb`, replace the two lines

```ruby
  config.active_job.queue_adapter = :solid_queue
  config.solid_queue.connects_to = { database: { writing: :queue } }
```
with
```ruby
  # Jobs run on Sidekiq; REDIS_URL points at ElastiCache.
  config.active_job.queue_adapter = :sidekiq
```
(Keep any comment above them that still makes sense, and delete any that mention Solid Queue.)

In `config/environments/development.rb`, after `config.active_job.verbose_enqueue_logs = true`, add:

```ruby
  # Run jobs through Sidekiq like production: start `bundle exec sidekiq` in a
  # second terminal.
  config.active_job.queue_adapter = :sidekiq
```

In `config/environments/test.rb`, after `config.active_storage.service = :test`, add:

```ruby
  # Jobs are collected, not run, unless a spec performs them explicitly.
  config.active_job.queue_adapter = :test
```

- [ ] **Step 6: Sidekiq configuration**

`config/sidekiq.yml`:

```yaml
# One process in development handles every queue. Production worker instances
# override the queues on the command line (part 5c).
:concurrency: <%= ENV.fetch("SIDEKIQ_CONCURRENCY", 3) %>
:queues:
  - [transcode_priority, 2]
  - [transcode, 1]
  - [default, 1]
  - [maintenance, 1]
```

`config/schedule.yml`:

```yaml
# Recurring jobs, loaded by sidekiq-cron when Sidekiq starts.
{}
```

`config/initializers/sidekiq.rb`:

```ruby
# frozen_string_literal: true

# Sidekiq reads REDIS_URL. Recurring jobs live in config/schedule.yml and are
# (re)loaded when a Sidekiq process starts, so the file is the only place to
# change them.
Sidekiq.configure_server do |config|
  config.on(:startup) do
    schedule = YAML.load_file(Rails.root.join("config/schedule.yml")) || {}
    Sidekiq::Cron::Job.load_from_hash!(schedule)
  end
end
```

- [ ] **Step 7: Dockerfile packages**

In `Dockerfile`, in the base-stage `apt-get install` line, replace `sqlite3` with `postgresql-client`. In the build-stage `apt-get install` line, add `libpq-dev` after `libyaml-dev`.

- [ ] **Step 8: Create the databases and run the suite**

```bash
bin/rails db:prepare
RAILS_ENV=test bin/rails db:prepare
bundle exec rspec
```
Expected: the databases are created and the schema loaded. The suite has 0 failures (the same examples as before, now on PostgreSQL).

- [ ] **Step 9: Sidekiq boots**

Run: `bundle exec sidekiq` in a second terminal.
Expected: the log shows `Booted Rails` … `Starting processing`, with no errors. Stop it with Ctrl-C.

- [ ] **Step 10: Commit**

```bash
git add -A Gemfile Gemfile.lock docker-compose.yml config db Dockerfile bin
git status --short   # .env must NOT appear
git commit -m "Move to PostgreSQL and Sidekiq on Redis (phase 5a)"
```

---

### Task 2: `Video` namespace, settings and `Video::Storage`

**Files:**
- Create: `app/services/video.rb`, `app/services/video/storage.rb`, `config/initializers/video.rb`, `lib/tasks/video_storage.rake`, `spec/support/video_storage.rb`
- Modify: `spec/rails_helper.rb` (load spec/support)
- Test: `spec/services/video/storage_spec.rb`

**Interfaces:**
- Produces:
  - `Video::SEGMENT_SECONDS = 6`, `Video::SEGMENT_PATTERN = "seg_%05d.ts"`, `Video.segment_name(index) → "seg_00012.ts"`.
  - Error classes: `Video::Error` and its subclasses `InvalidInput`, `TranscodeError`, `StorageUnavailable`, `VerificationError`.
- Produces: `Video::Storage.default`, `Video::Storage.reset!`, `Video::Storage.new(client:, bucket:, hls_storage_class: nil)`, with:

  | Method | Returns |
  |---|---|
  | `#ensure_bucket!` | |
  | `#put(key, body, content_type:, storage_class: nil)` | |
  | `#put_hls(key, body)` | content type from extension, HLS storage class |
  | `#upload_hls_file(key, path)` | |
  | `#upload_file(key, path, content_type:)` | multipart-capable |
  | `#read(key)` | `String` |
  | `#download(key, path)` | |
  | `#exist?(key)` | `Boolean` |
  | `#list(prefix)` | `Array<String>` |
  | `#delete_prefix(prefix)` | |
  | `#tag(key, tags_hash)` | |
  | `#tags(key)` | `Hash` |
  | `#url_for(key, expires_in: …)` | presigned GET `String` |

  Constants: `Storage::CONTENT_TYPES`, `Storage::TRANSCODED_TAG = { "transcoded" => "true" }`. Network and service errors become `Video::StorageUnavailable`.
- Produces: `Rails.configuration.x.transcode.slice_seconds` (Integer) and `.ffmpeg_threads` (Integer or nil).
- Produces: RSpec metadata `:video_storage`. Specs tagged with it get an existing, emptied test bucket (once per run) and a `video_storage` helper.

- [ ] **Step 1: Load spec/support**

In `spec/rails_helper.rb`, uncomment:

```ruby
Rails.root.glob('spec/support/**/*.rb').sort_by(&:to_s).each { |f| require f }
```

- [ ] **Step 2: Namespace and errors**

`app/services/video.rb`:

```ruby
# frozen_string_literal: true

# Chunked video transcoding (Phase 5). Shared HLS constants and the error
# classes jobs rescue by category:
#   InvalidInput       – not a usable video; retrying can't help
#   TranscodeError     – ffmpeg failed or timed out; worth retrying
#   StorageUnavailable – the bucket couldn't be reached; worth retrying
#   VerificationError  – the joined output doesn't match the source; fail loudly
module Video
  SEGMENT_SECONDS = 6
  SEGMENT_PATTERN = "seg_%05d.ts"

  def self.segment_name(index) = format(SEGMENT_PATTERN, index)

  class Error < StandardError; end
  class InvalidInput < Error; end
  class TranscodeError < Error; end
  class StorageUnavailable < Error; end
  class VerificationError < Error; end
end
```

- [ ] **Step 3: Settings**

`config/initializers/video.rb`:

```ruby
# frozen_string_literal: true

# Settings for video storage and chunked transcoding (Phase 5).
Rails.application.configure do
  # Dev/test: RustFS from docker-compose.yml. Production: AWS S3 with the
  # instance's IAM role, so no endpoint or keys are set there.
  endpoint = ENV.fetch("S3_ENDPOINT") { Rails.env.production? ? nil : "http://localhost:9000" }

  config.x.video_storage.bucket = ENV.fetch("VIDEO_BUCKET", "cohortly-#{Rails.env}")
  # INTELLIGENT_TIERING in production; RustFS rejects it, so unset locally.
  config.x.video_storage.hls_storage_class = ENV["HLS_STORAGE_CLASS"].presence
  config.x.video_storage.url_expiry = 6.hours
  config.x.video_storage.client_options = {
    region: ENV.fetch("AWS_REGION", "us-east-1"),
    endpoint:,
    force_path_style: endpoint.present?,
    access_key_id: ENV["S3_ACCESS_KEY"],
    secret_access_key: ENV["S3_SECRET_KEY"],
    # S3-compatible servers may reject the SDK's newer default checksums.
    request_checksum_calculation: "when_required",
    response_checksum_validation: "when_required"
  }.compact

  # Slice length must be a multiple of Video::SEGMENT_SECONDS (6).
  config.x.transcode.slice_seconds = Integer(ENV.fetch("TRANSCODE_SLICE_SECONDS", 60))
  # ffmpeg threads per slice; nil lets ffmpeg decide. Tuned by benchmark (5c).
  config.x.transcode.ffmpeg_threads = ENV["TRANSCODE_FFMPEG_THREADS"]&.then { Integer(_1) }
end
```

- [ ] **Step 4: Test-bucket support**

`spec/support/video_storage.rb`:

```ruby
# frozen_string_literal: true

# Specs tagged :video_storage talk to RustFS (docker compose up -d). The test
# bucket is created and emptied once per run, so leftovers from earlier runs
# (media ids repeat after db resets) can't confuse listings.
module VideoStorageHelper
  def self.prepare!
    return if @prepared

    storage = Video::Storage.default
    raise "Refusing to empty non-test bucket #{storage.bucket}" unless storage.bucket.end_with?("-test")

    storage.ensure_bucket!
    storage.delete_prefix("")
    @prepared = true
  rescue Video::StorageUnavailable => e
    raise "RustFS is not reachable (#{e.message}). Start it with: docker compose up -d"
  end

  def video_storage = Video::Storage.default
end

RSpec.configure do |config|
  config.include VideoStorageHelper, :video_storage
  config.before(:each, :video_storage) { VideoStorageHelper.prepare! }
end
```

- [ ] **Step 5: Write the failing spec**

`spec/services/video/storage_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"
require "net/http"

RSpec.describe Video::Storage, :video_storage do
  let(:prefix) { "spec/#{SecureRandom.hex(6)}/" }

  it "puts and reads an object" do
    video_storage.put("#{prefix}a.txt", "hello", content_type: "text/plain")

    expect(video_storage.read("#{prefix}a.txt")).to eq("hello")
    expect(video_storage.exist?("#{prefix}a.txt")).to be(true)
    expect(video_storage.exist?("#{prefix}missing.txt")).to be(false)
  end

  it "sets HLS content types from the extension" do
    video_storage.put_hls("#{prefix}index.m3u8", "#EXTM3U\n")
    video_storage.put_hls("#{prefix}seg_00000.ts", "ts")
    client = video_storage.instance_variable_get(:@client)

    expect(client.head_object(bucket: video_storage.bucket, key: "#{prefix}index.m3u8").content_type)
      .to eq(described_class::CONTENT_TYPES.fetch(".m3u8"))
    expect(client.head_object(bucket: video_storage.bucket, key: "#{prefix}seg_00000.ts").content_type)
      .to eq(described_class::CONTENT_TYPES.fetch(".ts"))
  end

  it "uploads and downloads a file" do
    Dir.mktmpdir do |dir|
      source = File.join(dir, "in.bin")
      File.binwrite(source, Random.bytes(1024))
      video_storage.upload_file("#{prefix}in.bin", source, content_type: "application/octet-stream")
      target = File.join(dir, "nested", "out.bin")
      video_storage.download("#{prefix}in.bin", target)

      expect(File.binread(target)).to eq(File.binread(source))
    end
  end

  it "lists and deletes by prefix, including an empty prefix" do
    3.times { |i| video_storage.put("#{prefix}x/#{i}", "x", content_type: "text/plain") }

    expect(video_storage.list("#{prefix}x/").size).to eq(3)
    video_storage.delete_prefix("#{prefix}x/")
    expect(video_storage.list("#{prefix}x/")).to be_empty
    expect { video_storage.delete_prefix("#{prefix}nothing-here/") }.not_to raise_error
  end

  it "tags objects" do
    video_storage.put("#{prefix}orig", "x", content_type: "video/mp4")
    video_storage.tag("#{prefix}orig", described_class::TRANSCODED_TAG)

    expect(video_storage.tags("#{prefix}orig")).to eq(described_class::TRANSCODED_TAG)
  end

  it "presigns GET URLs that work without credentials" do
    video_storage.put("#{prefix}p.txt", "signed", content_type: "text/plain")

    expect(Net::HTTP.get(URI(video_storage.url_for("#{prefix}p.txt")))).to eq("signed")
  end

  it "turns connection failures into StorageUnavailable" do
    options = Rails.configuration.x.video_storage.client_options.merge(endpoint: "http://localhost:1", retry_limit: 0)
    client = Aws::S3::Client.new(**options)
    broken = described_class.new(client:, bucket: "nope")

    expect { broken.read("x") }.to raise_error(Video::StorageUnavailable)
  end
end
```

- [ ] **Step 6: Run to verify it fails**

Run: `bundle exec rspec spec/services/video/storage_spec.rb`
Expected: FAIL with `uninitialized constant Video::Storage`

- [ ] **Step 7: Implement Storage**

`app/services/video/storage.rb`:

```ruby
# frozen_string_literal: true

require "aws-sdk-s3"
require "fileutils"

module Video
  # Thin wrapper over the S3 API for originals and HLS output. It talks to
  # S3 directly (not Active Storage) because chunk jobs need presigned URLs for
  # ffmpeg range reads, prefix listing/deletion and object tags. Service and
  # network errors become StorageUnavailable, which jobs retry.
  class Storage
    CONTENT_TYPES = {
      ".m3u8" => "application/vnd.apple.mpegurl",
      ".ts" => "video/mp2t"
    }.freeze
    TRANSCODED_TAG = { "transcoded" => "true" }.freeze
    DELETE_BATCH = 1000

    def self.default
      @default ||= begin
        settings = Rails.configuration.x.video_storage
        new(client: Aws::S3::Client.new(**settings.client_options),
            bucket: settings.bucket,
            hls_storage_class: settings.hls_storage_class)
      end
    end

    def self.reset!
      @default = nil
    end

    attr_reader :bucket

    def initialize(client:, bucket:, hls_storage_class: nil)
      @client = client
      @bucket = bucket
      @hls_storage_class = hls_storage_class
    end

    def ensure_bucket!
      guard do
        @client.head_bucket(bucket:)
      rescue Aws::S3::Errors::NotFound, Aws::S3::Errors::NoSuchBucket
        @client.create_bucket(bucket:)
      end
    end

    def put(key, body, content_type:, storage_class: nil)
      guard { @client.put_object(bucket:, key:, body:, content_type:, **{ storage_class: }.compact) }
    end

    # Playlists and segments: content type from the extension, stored in the
    # HLS storage class (Intelligent-Tiering in production).
    def put_hls(key, body)
      put(key, body, content_type: CONTENT_TYPES.fetch(File.extname(key)), storage_class: @hls_storage_class)
    end

    def upload_hls_file(key, path)
      File.open(path, "rb") { |io| put_hls(key, io) }
    end

    # Multipart-capable upload for large files (originals, mezzanines).
    def upload_file(key, path, content_type:)
      guard { Aws::S3::Object.new(bucket, key, client: @client).upload_file(path.to_s, content_type:) }
    end

    def read(key)
      guard { @client.get_object(bucket:, key:).body.read }
    end

    def download(key, path)
      FileUtils.mkdir_p(File.dirname(path))
      guard { @client.get_object(bucket:, key:, response_target: path.to_s) }
    end

    def exist?(key)
      guard do
        @client.head_object(bucket:, key:)
        true
      rescue Aws::S3::Errors::NotFound
        false
      end
    end

    def list(prefix)
      guard do
        @client.list_objects_v2(bucket:, prefix:).each_page.flat_map { |page| page.contents.map(&:key) }
      end
    end

    def delete_prefix(prefix)
      list(prefix).each_slice(DELETE_BATCH) do |keys|
        # S3-compatible servers reject an empty delete list, so only full batches are sent.
        guard { @client.delete_objects(bucket:, delete: { objects: keys.map { |key| { key: } } }) }
      end
    end

    def tag(key, tags)
      tag_set = tags.map { |k, v| { key: k.to_s, value: v.to_s } }
      guard { @client.put_object_tagging(bucket:, key:, tagging: { tag_set: }) }
    end

    def tags(key)
      guard { @client.get_object_tagging(bucket:, key:).tag_set.to_h { |t| [t.key, t.value] } }
    end

    def url_for(key, expires_in: Rails.configuration.x.video_storage.url_expiry)
      Aws::S3::Presigner.new(client: @client).presigned_url(:get_object, bucket:, key:, expires_in: expires_in.to_i)
    end

    private

    def guard
      yield
    rescue Aws::Errors::ServiceError, Seahorse::Client::NetworkingError, SystemCallError, IOError => e
      raise StorageUnavailable, "#{e.class}: #{e.message}"
    end
  end
end
```

- [ ] **Step 8: Dev bucket task**

`lib/tasks/video_storage.rake`:

```ruby
# frozen_string_literal: true

namespace :video_storage do
  desc "Create the video bucket (RustFS locally)"
  task setup: :environment do
    storage = Video::Storage.default
    storage.ensure_bucket!
    puts "Bucket #{storage.bucket} ready"
  end
end
```

- [ ] **Step 9: Run to verify it passes**

Run: `bundle exec rspec spec/services/video/storage_spec.rb && bin/rails video_storage:setup`
Expected: 7 examples, 0 failures, then `Bucket cohortly-development ready`

- [ ] **Step 10: Commit**

```bash
git add app/services/video.rb app/services/video/storage.rb config/initializers/video.rb lib/tasks/video_storage.rake spec/support/video_storage.rb spec/rails_helper.rb spec/services/video/storage_spec.rb
git commit -m "Add Video::Storage over S3-compatible storage (phase 5a)"
```

---

### Task 3: Test clips and `Video::Probe`

**Files:**
- Create: `spec/support/video_clips.rb`, `app/services/video/probe.rb`
- Test: `spec/services/video/probe_spec.rb`

**Interfaces:**
- Produces: `Video::Probe.call(source, require_duration: true) → Video::Probe::Result(duration:, width:, height:, audio:, format_name:)`, with `#audio?`, `#landscape?` and `#remux_needed?`.
  - `source` is a local path or an http(s) URL.
  - Width and height are the **display** size (rotation applied).
  - Raises `Video::InvalidInput`.
  - `Video::Probe::PLANNED_FORMAT` (the format name used when a Result is rebuilt from database columns).
- Produces `VideoClips.path(name) → Pathname` for these clips:

  | Name | Content |
  |---|---|
  | `:hd` | 1920×1080, 5.1 audio, `SECONDS` |
  | `:long` | 1920×1080, stereo, `LONG_SECONDS` |
  | `:no_audio` | 1280×720 |
  | `:small_odd` | 853×479 |
  | `:portrait` | `:hd` with 90° rotation |
  | `:short` | 640×360, `SHORT_SECONDS` |
  | `:webm_streamed` | VP9/Opus written to a pipe, so no index and no duration |
  | `:audio_only` | audio only |
  | `:not_video` | a text file |

  Also `VideoClips::SECONDS`, `SHORT_SECONDS`, `LONG_SECONDS` and `SIZES[name]`.

- [ ] **Step 1: Clip helper**

`spec/support/video_clips.rb`:

```ruby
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
    video = ["-f", "lavfi", "-i", "testsrc=size=#{size[:width]}x#{size[:height]}:rate=30:duration=#{seconds}"]
    tone = ["-f", "lavfi", "-i", "sine=frequency=440:duration=#{seconds}"]
    # yuv420p can't hold odd dimensions, so the odd clip is yuv444p.
    encode = ["-c:v", "libx264", "-preset", "ultrafast", "-pix_fmt", name == :small_odd ? "yuv444p" : "yuv420p"]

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
```

- [ ] **Step 2: Write the failing spec**

`spec/services/video/probe_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"
require "vips"

RSpec.describe Video::Probe do
  it "reads duration, display size, audio presence and container" do
    result = described_class.call(VideoClips.path(:hd))

    expect(result.duration).to be_within(0.1).of(VideoClips::SECONDS)
    expect([result.width, result.height]).to eq(VideoClips::SIZES[:hd].values_at(:width, :height))
    expect(result).to be_audio
    expect(result).to be_landscape
    expect(result).not_to be_remux_needed
  end

  it "reports display size for a rotated (portrait) video" do
    result = described_class.call(VideoClips.path(:portrait))

    expect([result.width, result.height]).to eq(VideoClips::SIZES[:portrait].values_at(:width, :height))
    expect(result).not_to be_landscape
  end

  it "reports no audio when there is none" do
    expect(described_class.call(VideoClips.path(:no_audio))).not_to be_audio
  end

  it "flags a streamed WebM for remuxing, and tolerates its missing duration when asked" do
    result = described_class.call(VideoClips.path(:webm_streamed), require_duration: false)

    expect(result).to be_remux_needed
    expect { described_class.call(VideoClips.path(:webm_streamed)) }
      .to raise_error(Video::InvalidInput, /duration/)
  end

  it "probes over HTTP", :video_storage do
    key = "spec/#{SecureRandom.hex(4)}/hd.mp4"
    video_storage.upload_file(key, VideoClips.path(:hd), content_type: "video/mp4")

    expect(described_class.call(video_storage.url_for(key)).duration).to be_within(0.1).of(VideoClips::SECONDS)
  end

  it "raises InvalidInput for unreadable, missing, audio-only and still-image input" do
    png = Rails.root.join("tmp/test_clips/still.png")
    Vips::Image.black(8, 8).pngsave(png.to_s)

    expect { described_class.call(VideoClips.path(:not_video)) }.to raise_error(Video::InvalidInput)
    expect { described_class.call(Rails.root.join("tmp/nope.mp4")) }.to raise_error(Video::InvalidInput)
    expect { described_class.call(VideoClips.path(:audio_only)) }.to raise_error(Video::InvalidInput, /no video/)
    expect { described_class.call(png) }.to raise_error(Video::InvalidInput)
  end
end
```

- [ ] **Step 3: Run to verify it fails**

Run: `bundle exec rspec spec/services/video/probe_spec.rb`
Expected: FAIL with `uninitialized constant Video::Probe`

- [ ] **Step 4: Implement**

`app/services/video/probe.rb`:

```ruby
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
      rotation.abs % 180 == 90 ? [height, width] : [width, height]
    end
  end
end
```

- [ ] **Step 5: Run to verify it passes**

Run: `bundle exec rspec spec/services/video/probe_spec.rb`
Expected: 6 examples, 0 failures (the first run generates the clips)

- [ ] **Step 6: Commit**

```bash
git add spec/support/video_clips.rb app/services/video/probe.rb spec/services/video/probe_spec.rb
git commit -m "Add Video::Probe and generated test clips (phase 5a)"
```

---

### Task 4: `Video::EncoderSelector` and `Video::Runner`

**Files:**
- Create: `app/services/video/encoder_selector.rb`, `app/services/video/runner.rb`
- Test: `spec/services/video/encoder_selector_spec.rb`, `spec/services/video/runner_spec.rb`

**Interfaces:**
- Produces: `Video::EncoderSelector.call → String` (memoized), `.reset!`, `.new(override: ENV["VIDEO_ENCODER"]).call`, `#usable?(encoder)`, `PREFERENCE`.
- Produces: `Video::Runner.run!(command, timeout:) → String` (stdout). Raises `Video::TranscodeError` on a non-zero exit (the message includes the stderr tail) or on timeout (after killing the process). `Runner::STDERR_TAIL_LINES`.

- [ ] **Step 1: Write the failing specs**

`spec/services/video/encoder_selector_spec.rb`:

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

  it "really test-encodes" do
    selector = described_class.new(override: nil)

    expect(selector.usable?("libx264")).to be(true)
    expect(selector.usable?("not_an_encoder")).to be(false)
  end
end
```

`spec/services/video/runner_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::Runner do
  it "returns stdout on success" do
    expect(described_class.run!(%w[ruby -e print(42)], timeout: 10)).to eq("42")
  end

  it "raises TranscodeError with the stderr tail on failure" do
    command = ["ruby", "-e", "warn 'first'; warn 'boom'; exit 3"]

    expect { described_class.run!(command, timeout: 10) }.to raise_error(Video::TranscodeError, /exited with 3.*boom/m)
  end

  it "kills the process and raises on timeout" do
    started = Process.clock_gettime(Process::CLOCK_MONOTONIC)

    expect { described_class.run!(%w[sleep 30], timeout: 0.3) }.to raise_error(Video::TranscodeError, /timed out/)
    expect(Process.clock_gettime(Process::CLOCK_MONOTONIC) - started).to be < 5
  end
end
```

- [ ] **Step 2: Run to verify they fail**

Run: `bundle exec rspec spec/services/video/encoder_selector_spec.rb spec/services/video/runner_spec.rb`
Expected: FAIL with `uninitialized constant`

- [ ] **Step 3: Implement**

`app/services/video/encoder_selector.rb`:

```ruby
# frozen_string_literal: true

require "open3"

module Video
  # Picks the fastest H.264 encoder that actually works on this machine.
  # Hardware encoders can be compiled into ffmpeg without the hardware being
  # present, so each candidate encodes one tiny frame. Cached per process.
  # ENV["VIDEO_ENCODER"] skips detection.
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

`app/services/video/runner.rb`:

```ruby
# frozen_string_literal: true

require "open3"

module Video
  # Runs an external command (ffmpeg) with a timeout. A hung encode must not
  # hold a worker thread forever, and an interrupted thread (worker shutdown)
  # must not leave ffmpeg running.
  module Runner
    STDERR_TAIL_LINES = 20

    module_function

    def run!(command, timeout:)
      Open3.popen3(*command) do |stdin, stdout, stderr, wait|
        stdin.close
        # Drain both pipes on threads so a chatty process can't block on a full pipe.
        out_reader = Thread.new { stdout.read }
        err_reader = Thread.new { stderr.read }

        unless wait.join(timeout)
          Process.kill("KILL", wait.pid)
          wait.join
          raise TranscodeError, "#{command.first} timed out after #{timeout.round(1)}s"
        end

        status = wait.value
        unless status.success?
          tail = err_reader.value.to_s.lines.last(STDERR_TAIL_LINES).join
          raise TranscodeError, "#{command.first} exited with #{status.exitstatus}: #{tail}"
        end

        out_reader.value
      ensure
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

- [ ] **Step 4: Run to verify they pass**

Run: `bundle exec rspec spec/services/video/encoder_selector_spec.rb spec/services/video/runner_spec.rb`
Expected: 7 examples, 0 failures

- [ ] **Step 5: Commit**

```bash
git add app/services/video/encoder_selector.rb app/services/video/runner.rb spec/services/video/encoder_selector_spec.rb spec/services/video/runner_spec.rb
git commit -m "Add Video::EncoderSelector and Video::Runner (phase 5a)"
```

---

### Task 5: Renditions, slice plan and ffmpeg commands (pure)

**Files:**
- Create: `app/services/video/renditions.rb`, `app/services/video/slice_plan.rb`, `app/services/video/chunk_command.rb`, `app/services/video/audio_command.rb`
- Test: `spec/services/video/renditions_spec.rb`, `spec/services/video/slice_plan_spec.rb`, `spec/services/video/chunk_command_spec.rb`, `spec/services/video/audio_command_spec.rb`

**Interfaces:**
- Consumes: `Video::Probe::Result`, `Video::SEGMENT_SECONDS`, `Video::SEGMENT_PATTERN`.
- Produces: `Video::Renditions`:
  - `Rendition(short_side:, bitrate:)` with `#name` (`"1080p"`) and `#bitrate_bps`.
  - `LADDER`, `AUDIO_BITRATE = "128k"`, `AUDIO_BITRATE_BPS`, `AUDIO_CODEC = "mp4a.40.2"`.
  - Methods: `.for_probe(probe) → Array<Rendition>`, `.scale(rendition, probe) → "-2:1080"`, `.resolution(rendition, probe) → "1920x1080"`, `.codecs(rendition) → "avc1.640028"`.
- Produces: `Video::SlicePlan`:
  - `.call(duration:, slice_seconds:) → Array<[start, length]>` (the start is an Integer)
  - `.segment_count(length) → Integer`
  - `MIN_TAIL_SECONDS = 1`
- Produces: `Video::ChunkCommand.build(input:, output_dir:, start:, duration:, encoder:, probe:, threads: nil) → Array<String>`. Output is `<output_dir>/stream_<name>/seg_%05d.ts` numbered from `start / 6`, plus `…/index.m3u8`.
- Produces: `Video::AudioCommand.build(input:, output_dir:) → Array<String>`. Output is `<output_dir>/audio/seg_%05d.ts` + `index.m3u8`. The caller creates `<output_dir>/audio`.

- [ ] **Step 1: Write the failing specs**

`spec/services/video/renditions_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::Renditions do
  def probe(width, height) = Video::Probe::Result.new(duration: 10.0, width:, height:, audio: true, format_name: "mov")

  let(:top) { described_class::LADDER.first }
  let(:bottom) { described_class::LADDER.last }

  it "returns the ladder for a 1080p source, and for portrait 1080x1920 too (short side)" do
    expect(described_class.for_probe(probe(1920, 1080)).map(&:name)).to eq(%w[1080p 720p])
    expect(described_class.for_probe(probe(1080, 1920)).map(&:name)).to eq(%w[1080p 720p])
  end

  it "never upscales" do
    expect(described_class.for_probe(probe(1280, 720)).map(&:name)).to eq(%w[720p])
  end

  it "uses the short side rounded down to even below the ladder" do
    renditions = described_class.for_probe(probe(853, 479))

    expect(renditions.map(&:short_side)).to eq([478])
    expect(renditions.first.bitrate).to eq(bottom.bitrate)
  end

  it "scales landscape by height and portrait by width" do
    expect(described_class.scale(top, probe(1920, 1080))).to eq("-2:1080")
    expect(described_class.scale(top, probe(1080, 1920))).to eq("1080:-2")
  end

  it "computes the output resolution the way ffmpeg's -2 does (nearest even)" do
    expect(described_class.resolution(bottom, probe(1920, 1080))).to eq("1280x720")
    expect(described_class.resolution(bottom, probe(1080, 1920))).to eq("720x1280")
    expect(described_class.resolution(described_class.for_probe(probe(853, 479)).first, probe(853, 479))).to eq("852x478")
  end

  it "exposes bitrates in bits per second" do
    expect(top.bitrate_bps).to eq(5_000_000)
  end
end
```

`spec/services/video/slice_plan_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::SlicePlan do
  let(:slice) { Video::SEGMENT_SECONDS * 10 }

  it "cuts fixed-length slices with a shorter last one" do
    slices = described_class.call(duration: slice * 2 + 20.5, slice_seconds: slice)

    expect(slices).to eq([[0, slice], [slice, slice], [slice * 2, 20.5]])
  end

  it "returns one slice for a video shorter than a slice" do
    expect(described_class.call(duration: 2.5, slice_seconds: slice)).to eq([[0, 2.5]])
  end

  it "merges a tail shorter than MIN_TAIL_SECONDS into the previous slice" do
    tail = described_class::MIN_TAIL_SECONDS / 2.0
    slices = described_class.call(duration: slice * 2 + tail, slice_seconds: slice)

    expect(slices).to eq([[0, slice], [slice, slice + tail]])
  end

  it "does not add an empty slice when the duration is an exact multiple" do
    expect(described_class.call(duration: slice * 2, slice_seconds: slice).size).to eq(2)
  end

  it "rejects a slice length that isn't a multiple of the segment length" do
    expect { described_class.call(duration: 100, slice_seconds: Video::SEGMENT_SECONDS + 1) }
      .to raise_error(ArgumentError)
  end

  it "counts segments per slice" do
    expect(described_class.segment_count(slice)).to eq(slice / Video::SEGMENT_SECONDS)
    expect(described_class.segment_count(20.5)).to eq(4)
    expect(described_class.segment_count(slice + 0.5)).to eq(slice / Video::SEGMENT_SECONDS + 1)
  end
end
```

`spec/services/video/chunk_command_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::ChunkCommand do
  def probe(width: 1920, height: 1080) = Video::Probe::Result.new(duration: 300.0, width:, height:, audio: true, format_name: "mov")
  def value_after(args, flag) = args[args.index(flag) + 1]

  let(:start) { Video::SEGMENT_SECONDS * 20 }
  let(:length) { Video::SEGMENT_SECONDS * 10 }

  def build(encoder: "libx264", threads: nil, **probe_args)
    described_class.build(input: "https://s3/src.mp4?sig", output_dir: "/tmp/out", start:, duration: length,
                          encoder:, probe: probe(**probe_args), threads:)
  end

  it "seeks the input to its slice and stays silent (audio is separate)" do
    args = build

    expect(args.index("-ss")).to be < args.index("-i")
    expect(value_after(args, "-ss")).to eq(start.to_s)
    expect(value_after(args, "-t")).to eq(length.to_s)
    expect(value_after(args, "-i")).to eq("https://s3/src.mp4?sig")
    expect(args).to include("-an")
    expect(args).not_to include("-c:a")
  end

  it "keeps timestamps and segment numbers continuous across slices" do
    args = build

    expect(value_after(args, "-output_ts_offset")).to eq(start.to_s)
    expect(value_after(args, "-start_number")).to eq((start / Video::SEGMENT_SECONDS).to_s)
    expect(value_after(args, "-force_key_frames")).to eq("expr:gte(t,n_forced*#{Video::SEGMENT_SECONDS})")
    expect(value_after(args, "-hls_time")).to eq(Video::SEGMENT_SECONDS.to_s)
  end

  it "writes one video-only variant per rendition" do
    args = build

    expect(value_after(args, "-filter_complex")).to eq("[0:v]split=2[s0][s1];[s0]scale=-2:1080[v0];[s1]scale=-2:720[v1]")
    expect(value_after(args, "-var_stream_map")).to eq("v:0,name:1080p v:1,name:720p")
    expect(value_after(args, "-hls_segment_filename")).to eq("/tmp/out/stream_%v/#{Video::SEGMENT_PATTERN}")
    expect(args.last).to eq("/tmp/out/stream_%v/index.m3u8")
  end

  it "scales portrait by width" do
    expect(value_after(build(width: 1080, height: 1920), "-filter_complex")).to include("scale=1080:-2")
  end

  it "adds hardware decoding only for hardware encoders, before -i" do
    args = build(encoder: "h264_videotoolbox")

    expect(value_after(args, "-hwaccel")).to eq("videotoolbox")
    expect(args.index("-hwaccel")).to be < args.index("-i")
    expect(build(encoder: "libx264")).not_to include("-hwaccel")
  end

  it "passes -threads only when configured" do
    expect(value_after(build(threads: 8), "-threads")).to eq("8")
    expect(build).not_to include("-threads")
  end
end
```

`spec/services/video/audio_command_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::AudioCommand do
  def value_after(args, flag) = args[args.index(flag) + 1]

  it "encodes the whole audio track once as stereo AAC HLS" do
    args = described_class.build(input: "https://s3/src.mp4?sig", output_dir: "/tmp/out")

    expect(args).to include("-vn")
    expect(args).not_to include("-ss")
    expect(value_after(args, "-c:a")).to eq("aac")
    expect(value_after(args, "-ac")).to eq("2")
    expect(value_after(args, "-b:a")).to eq(Video::Renditions::AUDIO_BITRATE)
    expect(value_after(args, "-hls_time")).to eq(Video::SEGMENT_SECONDS.to_s)
    expect(value_after(args, "-hls_segment_filename")).to eq("/tmp/out/audio/#{Video::SEGMENT_PATTERN}")
    expect(args.last).to eq("/tmp/out/audio/index.m3u8")
  end
end
```

- [ ] **Step 2: Run to verify they fail**

Run: `bundle exec rspec spec/services/video/renditions_spec.rb spec/services/video/slice_plan_spec.rb spec/services/video/chunk_command_spec.rb spec/services/video/audio_command_spec.rb`
Expected: FAIL with `uninitialized constant`

- [ ] **Step 3: Implement**

`app/services/video/renditions.rb`:

```ruby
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
      short = [probe.width, probe.height].min
      fitting = LADDER.select { |r| r.short_side <= short }
      return fitting if fitting.any?

      # Below the ladder: keep the source size, even for yuv420p.
      [Rendition.new(short_side: short - short % 2, bitrate: LADDER.last.bitrate)]
    end

    def scale(rendition, probe)
      probe.landscape? ? "-2:#{rendition.short_side}" : "#{rendition.short_side}:-2"
    end

    # Mirrors ffmpeg's "-2": keep the aspect ratio, round to the nearest even number.
    def resolution(rendition, probe)
      short, long = [probe.width, probe.height].minmax
      scaled_long = ((long * rendition.short_side / short.to_f) / 2).round * 2
      probe.landscape? ? "#{scaled_long}x#{rendition.short_side}" : "#{rendition.short_side}x#{scaled_long}"
    end

    # H.264 High profile; level 4.0 for 1080p, 3.1 below.
    def codecs(rendition)
      rendition.short_side >= 1080 ? "avc1.640028" : "avc1.64001f"
    end
  end
end
```

`app/services/video/slice_plan.rb`:

```ruby
# frozen_string_literal: true

module Video
  # Divides a video's duration into fixed-length time slices, one per chunk
  # job. Pure arithmetic: no file is cut. Slice length is a multiple of the
  # segment length so segment numbers line up across slices.
  module SlicePlan
    # A tail shorter than this joins the previous slice, so no chunk encodes a
    # handful of frames (or none).
    MIN_TAIL_SECONDS = 1
    EPSILON = 0.001

    module_function

    def call(duration:, slice_seconds:)
      unless slice_seconds.positive? && (slice_seconds % SEGMENT_SECONDS).zero?
        raise ArgumentError, "slice_seconds must be a positive multiple of #{SEGMENT_SECONDS}"
      end

      slices = []
      start = 0
      while start < duration - EPSILON
        slices << [start, [slice_seconds, duration - start].min.round(3)]
        start += slice_seconds
      end

      if slices.size > 1 && slices.last.last < MIN_TAIL_SECONDS
        tail = slices.pop
        slices.last[1] = (slices.last.last + tail.last).round(3)
      end
      slices
    end

    def segment_count(length)
      ((length - EPSILON) / SEGMENT_SECONDS).ceil
    end
  end
end
```

`app/services/video/chunk_command.rb`:

```ruby
# frozen_string_literal: true

module Video
  # ffmpeg arguments for one video slice. ffmpeg reads only this slice's time
  # range from the source URL (HTTP range requests), encodes every rendition,
  # and writes HLS segments whose timestamps and numbers continue from the
  # previous slice, so the slices join into one seamless stream.
  module ChunkCommand
    HWACCEL = { "h264_videotoolbox" => "videotoolbox", "h264_nvenc" => "cuda" }.freeze

    module_function

    def build(input:, output_dir:, start:, duration:, encoder:, probe:, threads: nil)
      renditions = Renditions.for_probe(probe)
      [
        "ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error", "-y",
        *(HWACCEL.key?(encoder) ? ["-hwaccel", HWACCEL.fetch(encoder)] : []),
        "-ss", seconds(start), "-t", seconds(duration),
        "-i", input.to_s,
        "-an",
        "-filter_complex", filter_graph(renditions, probe),
        *renditions.each_index.flat_map { |i| ["-map", "[v#{i}]"] },
        "-c:v", encoder,
        *(encoder == "libx264" ? ["-preset", "veryfast"] : []),
        *(threads ? ["-threads", threads.to_s] : []),
        *renditions.each_with_index.flat_map { |r, i| ["-b:v:#{i}", r.bitrate] },
        "-pix_fmt", "yuv420p",
        "-force_key_frames", "expr:gte(t,n_forced*#{SEGMENT_SECONDS})",
        "-output_ts_offset", seconds(start),
        "-f", "hls", "-hls_time", SEGMENT_SECONDS.to_s, "-hls_playlist_type", "vod",
        "-start_number", (start / SEGMENT_SECONDS).round.to_s,
        "-hls_segment_filename", File.join(output_dir.to_s, "stream_%v", SEGMENT_PATTERN),
        "-var_stream_map", renditions.each_with_index.map { |r, i| "v:#{i},name:#{r.name}" }.join(" "),
        File.join(output_dir.to_s, "stream_%v", "index.m3u8")
      ]
    end

    def filter_graph(renditions, probe)
      split = "[0:v]split=#{renditions.size}" + renditions.each_index.map { |i| "[s#{i}]" }.join
      scales = renditions.each_with_index.map { |r, i| "[s#{i}]scale=#{Renditions.scale(r, probe)}[v#{i}]" }
      ([split] + scales).join(";")
    end

    # 120 → "120", 20.5 → "20.5"
    def seconds(value)
      rounded = value.to_f.round(3)
      rounded == rounded.to_i ? rounded.to_i.to_s : rounded.to_s
    end
  end
end
```

`app/services/video/audio_command.rb`:

```ruby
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
  end
end
```

- [ ] **Step 4: Run to verify they pass**

Run: `bundle exec rspec spec/services/video/renditions_spec.rb spec/services/video/slice_plan_spec.rb spec/services/video/chunk_command_spec.rb spec/services/video/audio_command_spec.rb`
Expected: 0 failures

- [ ] **Step 5: Commit**

```bash
git add app/services/video/renditions.rb app/services/video/slice_plan.rb app/services/video/chunk_command.rb app/services/video/audio_command.rb spec/services/video/renditions_spec.rb spec/services/video/slice_plan_spec.rb spec/services/video/chunk_command_spec.rb spec/services/video/audio_command_spec.rb
git commit -m "Add renditions, slice plan and ffmpeg commands (phase 5a)"
```

---

### Task 6: `Video::PosterExtractor` and `Video::Remuxer`

**Files:**
- Create: `app/services/video/poster_extractor.rb`, `app/services/video/remuxer.rb`
- Test: `spec/services/video/poster_extractor_spec.rb`, `spec/services/video/remuxer_spec.rb`

**Interfaces:**
- Consumes: `Video::Runner.run!`, `Video::Probe.call`.
- Produces: `Video::PosterExtractor.call(source, duration:) → String` (JPEG bytes; falls back to the first frame; raises `Video::TranscodeError`), `POSITION = 0.1`, `TIMEOUT`.
- Produces: `Video::Remuxer.call(source, output_path)` writes a seekable MKV (first video stream plus first audio stream if present) without re-encoding. `Remuxer::MEZZANINE_NAME = "mezzanine.mkv"`, `CONTENT_TYPE = "video/x-matroska"`, `TIMEOUT`.

- [ ] **Step 1: Write the failing specs**

`spec/services/video/poster_extractor_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"
require "vips"

RSpec.describe Video::PosterExtractor do
  def decode(bytes) = Vips::Image.new_from_buffer(bytes, "")

  it "returns an upright JPEG at the display size" do
    image = decode(described_class.call(VideoClips.path(:portrait), duration: VideoClips::SECONDS))

    expect([image.width, image.height]).to eq(VideoClips::SIZES[:portrait].values_at(:width, :height))
  end

  it "falls back to the first frame past the end, and works on a 1-second clip" do
    expect(described_class.call(VideoClips.path(:short), duration: VideoClips::SHORT_SECONDS * 100)).not_to be_empty
    expect(described_class.call(VideoClips.path(:short), duration: VideoClips::SHORT_SECONDS)).not_to be_empty
  end

  it "raises TranscodeError when no frame can be read" do
    expect { described_class.call(VideoClips.path(:not_video), duration: 1.0) }.to raise_error(Video::TranscodeError)
  end
end
```

`spec/services/video/remuxer_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::Remuxer do
  it "turns a streamed WebM (no duration) into a seekable MKV with a duration" do
    Dir.mktmpdir do |dir|
      output = File.join(dir, described_class::MEZZANINE_NAME)
      described_class.call(VideoClips.path(:webm_streamed), output)
      result = Video::Probe.call(output)

      expect(result.duration).to be_within(0.2).of(VideoClips::SECONDS)
      expect(result).to be_audio
      expect([result.width, result.height]).to eq(VideoClips::SIZES[:webm_streamed].values_at(:width, :height))
    end
  end

  it "keeps a file without audio" do
    Dir.mktmpdir do |dir|
      output = File.join(dir, described_class::MEZZANINE_NAME)
      described_class.call(VideoClips.path(:no_audio), output)

      expect(Video::Probe.call(output)).not_to be_audio
    end
  end
end
```

- [ ] **Step 2: Run to verify they fail**

Run: `bundle exec rspec spec/services/video/poster_extractor_spec.rb spec/services/video/remuxer_spec.rb`
Expected: FAIL with `uninitialized constant`

- [ ] **Step 3: Implement**

`app/services/video/poster_extractor.rb`:

```ruby
# frozen_string_literal: true

require "open3"

module Video
  # One JPEG frame for the poster. 10% in usually skips black intro frames; if
  # that position yields nothing, the first frame is used.
  module PosterExtractor
    POSITION = 0.1
    TIMEOUT = 2.minutes

    module_function

    def call(source, duration:)
      frame_at(source, duration * POSITION).presence ||
        frame_at(source, 0).presence ||
        raise(TranscodeError, "could not extract a poster frame")
    end

    def frame_at(source, seconds)
      Runner.run!(
        ["ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error",
         "-ss", seconds.to_s, "-i", source.to_s,
         "-frames:v", "1", "-q:v", "2", "-f", "image2", "-c:v", "mjpeg", "-"],
        timeout: TIMEOUT
      ).b
    rescue TranscodeError
      ""
    end
  end
end
```

`app/services/video/remuxer.rb`:

```ruby
# frozen_string_literal: true

module Video
  # Rewrites a container without re-encoding (-c copy) into MKV, which gets a
  # seek index and a duration. Browser-recorded WebM has neither, and slices
  # need both for range reads.
  module Remuxer
    MEZZANINE_NAME = "mezzanine.mkv"
    CONTENT_TYPE = "video/x-matroska"
    TIMEOUT = 30.minutes

    module_function

    def call(source, output_path)
      Runner.run!(
        ["ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error", "-y",
         "-i", source.to_s,
         "-map", "0:v:0", "-map", "0:a:0?", "-c", "copy",
         "-f", "matroska", output_path.to_s],
        timeout: TIMEOUT
      )
    end
  end
end
```

- [ ] **Step 4: Run to verify they pass**

Run: `bundle exec rspec spec/services/video/poster_extractor_spec.rb spec/services/video/remuxer_spec.rb`
Expected: 5 examples, 0 failures

- [ ] **Step 5: Commit**

```bash
git add app/services/video/poster_extractor.rb app/services/video/remuxer.rb spec/services/video/poster_extractor_spec.rb spec/services/video/remuxer_spec.rb
git commit -m "Add poster extraction and remux fallback (phase 5a)"
```

---

### Task 7: `Video::Playlists`

**Files:**
- Create: `app/services/video/playlists.rb`
- Test: `spec/services/video/playlists_spec.rb`

**Interfaces:**
- Consumes: `Video::Renditions`, `Video.segment_name`.
- Produces: `Video::Playlists` with:
  - `.durations(text) → Array<Float>` (parses `#EXTINF`)
  - `.media(durations) → String` (segments `seg_00000.ts` onwards)
  - `.master(renditions, probe) → String`
  - constants `MASTER = "master.m3u8"`, `INDEX = "index.m3u8"`, `AUDIO_GROUP = "aud"`, `AUDIO_DIR = "audio"`
  - `.stream_dir(rendition) → "stream_1080p"`

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::Playlists do
  def probe(audio: true) = Video::Probe::Result.new(duration: 20.0, width: 1920, height: 1080, audio:, format_name: "mov")

  let(:full) { Video::SEGMENT_SECONDS.to_f }

  it "parses segment durations" do
    text = "#EXTM3U\n#EXTINF:6.000000,\nseg_00002.ts\n#EXTINF:2.5,\nseg_00003.ts\n#EXT-X-ENDLIST\n"

    expect(described_class.durations(text)).to eq([6.0, 2.5])
  end

  it "builds a VOD media playlist numbered from zero" do
    text = described_class.media([full, full, 2.5])

    expect(text).to start_with("#EXTM3U\n")
    expect(text).to include("#EXT-X-PLAYLIST-TYPE:VOD", "#EXT-X-TARGETDURATION:#{full.ceil}", "#EXT-X-ENDLIST")
    expect(text.scan(/^seg_\d+\.ts$/)).to eq([Video.segment_name(0), Video.segment_name(1), Video.segment_name(2)])
    expect(described_class.durations(text)).to eq([full, full, 2.5])
  end

  it "builds a master playlist with an audio group" do
    renditions = Video::Renditions.for_probe(probe)
    text = described_class.master(renditions, probe)

    expect(text).to include(%(#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="#{described_class::AUDIO_GROUP}"))
    expect(text).to include(%(URI="#{described_class::AUDIO_DIR}/#{described_class::INDEX}"))
    expect(text).to include("RESOLUTION=1920x1080", "RESOLUTION=1280x720", %(AUDIO="#{described_class::AUDIO_GROUP}"))
    expect(text).to include("stream_1080p/index.m3u8", "stream_720p/index.m3u8")
    expect(text).to include(%(CODECS="avc1.640028,#{Video::Renditions::AUDIO_CODEC}"))
    expect(text).to include("BANDWIDTH=#{renditions.first.bitrate_bps + Video::Renditions::AUDIO_BITRATE_BPS}")
  end

  it "omits the audio group when the source has no audio" do
    text = described_class.master(Video::Renditions.for_probe(probe(audio: false)), probe(audio: false))

    expect(text).not_to include("EXT-X-MEDIA", "AUDIO=", Video::Renditions::AUDIO_CODEC)
  end
end
```

- [ ] **Step 2: Run to verify it fails**

Run: `bundle exec rspec spec/services/video/playlists_spec.rb`
Expected: FAIL with `uninitialized constant Video::Playlists`

- [ ] **Step 3: Implement**

`app/services/video/playlists.rb`:

```ruby
# frozen_string_literal: true

module Video
  # Builds the final HLS playlists from the segment durations each slice
  # recorded. Slices number their segments globally, so the media playlist is
  # simply seg_00000.ts … in order.
  module Playlists
    MASTER = "master.m3u8"
    INDEX = "index.m3u8"
    AUDIO_GROUP = "aud"
    AUDIO_DIR = "audio"

    module_function

    def durations(text)
      text.scan(/^#EXTINF:([\d.]+),/).flatten.map(&:to_f)
    end

    def media(durations)
      lines = [
        "#EXTM3U", "#EXT-X-VERSION:3",
        "#EXT-X-TARGETDURATION:#{durations.max.to_f.ceil}",
        "#EXT-X-MEDIA-SEQUENCE:0", "#EXT-X-PLAYLIST-TYPE:VOD"
      ]
      durations.each_with_index do |duration, index|
        lines << format("#EXTINF:%.6f,", duration) << Video.segment_name(index)
      end
      lines << "#EXT-X-ENDLIST"
      lines.join("\n") + "\n"
    end

    def stream_dir(rendition) = "stream_#{rendition.name}"

    def master(renditions, probe)
      lines = ["#EXTM3U", "#EXT-X-VERSION:3"]
      if probe.audio?
        lines << %(#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="#{AUDIO_GROUP}",NAME="default",DEFAULT=YES,) +
                 %(AUTOSELECT=YES,URI="#{AUDIO_DIR}/#{INDEX}")
      end
      renditions.each do |rendition|
        bandwidth = rendition.bitrate_bps + (probe.audio? ? Renditions::AUDIO_BITRATE_BPS : 0)
        codecs = [Renditions.codecs(rendition), (Renditions::AUDIO_CODEC if probe.audio?)].compact.join(",")
        attributes = ["BANDWIDTH=#{bandwidth}", "RESOLUTION=#{Renditions.resolution(rendition, probe)}", %(CODECS="#{codecs}")]
        attributes << %(AUDIO="#{AUDIO_GROUP}") if probe.audio?
        lines << "#EXT-X-STREAM-INF:#{attributes.join(",")}" << "#{stream_dir(rendition)}/#{INDEX}"
      end
      lines.join("\n") + "\n"
    end
  end
end
```

- [ ] **Step 4: Run to verify it passes**

Run: `bundle exec rspec spec/services/video/playlists_spec.rb`
Expected: 4 examples, 0 failures

- [ ] **Step 5: Commit**

```bash
git add app/services/video/playlists.rb spec/services/video/playlists_spec.rb
git commit -m "Add HLS playlist builder (phase 5a)"
```

---

### Task 8: Transcode and chunk models, MediaFile columns, exactly-once fan-in

**Files:**
- Create: `db/migrate/<timestamp>_create_transcodes.rb` (via generator), `app/models/transcode.rb`, `app/models/transcode_chunk.rb`
- Modify: `app/models/media_file.rb`
- Test: `spec/models/transcode_spec.rb`, `spec/models/transcode_fan_in_spec.rb`, `spec/models/media_file_spec.rb`

**Interfaces:**
- Consumes: `Video::Probe::Result`, `Video::Playlists::MASTER`.
- Produces `Transcode`:
  - Statuses `planning|encoding|assembling|ready|failed|superseded` (`ACTIVE`). `has_many :chunks` (ordered by index). `belongs_to :media_file`.
  - `.slice_seconds`, `PRIORITY_MAX_DURATION = 10.minutes`, `#queue_name → "transcode_priority" | "transcode"`.
  - `#output_prefix → "media/<media_file_id>/hls/<id>/"`, `#master_key`, `#probe_result → Probe::Result`, `#video_segment_durations`, `#audio_segment_durations`.
  - `#complete_piece!(chunk, segment_durations:) → Boolean` (true only for the single call that completes the last piece; that call enqueues `AssembleTranscodeJob`).
  - `#fail!(reason)` (active → failed; propagates to the media file if current) and `#finish! → Boolean` (assembling → ready; propagates).
- Produces `TranscodeChunk`: kinds `video|audio`, statuses `pending|encoding|done|failed`, `#start!`, `#fail!(reason)` (also fails the transcode), `#job_class`.
- Produces on `MediaFile`:
  - Columns `status` (default `ready`), `source_key`, `current_transcode_id`, `duration`, `hls_key`, `failure_reason`; enum `status`.
  - `has_many :transcodes`, `belongs_to :current_transcode`, `has_one_attached :poster`.
  - Constants: `VIDEO_SIZE_LIMIT = 20.gigabytes`, `AUDIO_SIZE_LIMIT = 99.megabytes` (replaces `AUDIOVISUAL_SIZE_LIMIT`).
  - Methods: `#video?`, `#start_transcode!(source_key) → Transcode` (supersedes older transcodes; enqueues `PlanTranscodeJob`), `#apply_poster!(jpeg_bytes)`, `#transcode_ready!(transcode)`, `#transcode_failed!(transcode, reason)`.

`AssembleTranscodeJob` and `PlanTranscodeJob` are created in later tasks. Until then, their `perform_later` calls are only checked with the test adapter, so this task adds empty job stubs in Step 4 and later tasks replace them.

- [ ] **Step 1: Migration**

Run: `bin/rails generate migration CreateTranscodes`

```ruby
class CreateTranscodes < ActiveRecord::Migration[8.1]
  def change
    create_table :transcodes do |t|
      t.references :media_file, null: false, foreign_key: true
      t.string :status, null: false, default: "planning"
      t.string :source_key, null: false
      t.float :duration
      t.integer :width
      t.integer :height
      t.boolean :has_audio
      t.integer :pieces_total, null: false, default: 0
      t.integer :pieces_done, null: false, default: 0
      t.text :failure_reason
      t.datetime :started_at
      t.datetime :finished_at
      t.timestamps
    end
    add_index :transcodes, :status

    create_table :transcode_chunks do |t|
      t.references :transcode, null: false, foreign_key: { on_delete: :cascade }
      t.integer :index, null: false
      t.string :kind, null: false
      t.float :start_seconds, null: false
      t.float :duration_seconds, null: false
      t.string :status, null: false, default: "pending"
      t.integer :attempts, null: false, default: 0
      t.float :segment_durations, array: true, null: false, default: []
      t.text :error
      t.datetime :started_at
      t.datetime :finished_at
      t.timestamps
    end
    add_index :transcode_chunks, %i[transcode_id index], unique: true
    add_index :transcode_chunks, :status

    # Existing rows (and all images/audio) are ready; videos switch to processing.
    add_column :media_files, :status, :string, null: false, default: "ready"
    add_column :media_files, :source_key, :string
    add_reference :media_files, :current_transcode, foreign_key: { to_table: :transcodes, on_delete: :nullify }
    add_column :media_files, :duration, :float
    add_column :media_files, :hls_key, :string
    add_column :media_files, :failure_reason, :text
    add_index :media_files, :status
  end
end
```

Run: `bin/rails db:migrate && RAILS_ENV=test bin/rails db:prepare`
Expected: `db/schema.rb` shows both tables and the new `media_files` columns.

- [ ] **Step 2: Write the failing model specs**

`spec/models/transcode_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Transcode, type: :model do
  include ActiveJob::TestHelper

  let(:media_file) { MediaFile.create!(status: "processing") }
  let(:transcode) { media_file.start_transcode!("uploads/#{media_file.id}/x/original.mp4") }

  def add_chunks(count)
    chunks = Array.new(count) do |i|
      transcode.chunks.create!(index: i, kind: "video", start_seconds: i * Transcode.slice_seconds,
                               duration_seconds: Transcode.slice_seconds)
    end
    transcode.update!(status: "encoding", pieces_total: count)
    chunks
  end

  it "builds its output prefix and master key from the media file and its own id" do
    expect(transcode.output_prefix).to eq("media/#{media_file.id}/hls/#{transcode.id}/")
    expect(transcode.master_key).to eq("#{transcode.output_prefix}#{Video::Playlists::MASTER}")
  end

  it "routes short videos to the priority queue" do
    transcode.update!(duration: (Transcode::PRIORITY_MAX_DURATION - 1.second).to_f)
    expect(transcode.queue_name).to eq("transcode_priority")

    transcode.update!(duration: (Transcode::PRIORITY_MAX_DURATION + 1.second).to_f)
    expect(transcode.queue_name).to eq("transcode")
  end

  it "rebuilds a probe result from its columns" do
    transcode.update!(duration: 12.5, width: 1920, height: 1080, has_audio: false)

    expect(transcode.probe_result).to have_attributes(duration: 12.5, width: 1920, height: 1080, audio?: false)
    expect(transcode.probe_result).not_to be_remux_needed
  end

  it "completes pieces once each and enqueues assemble only for the last" do
    first, second = add_chunks(2)

    expect(transcode.complete_piece!(first, segment_durations: [6.0])).to be(false)
    expect(transcode.complete_piece!(first, segment_durations: [6.0])).to be(false) # duplicate delivery
    expect { expect(transcode.complete_piece!(second, segment_durations: [6.0])).to be(true) }
      .to have_enqueued_job(AssembleTranscodeJob).with(transcode)
    expect(transcode.reload).to have_attributes(pieces_done: 2, status: "assembling")
    expect(first.reload).to be_done
  end

  it "does not assemble a transcode that failed meanwhile" do
    only = add_chunks(1).first
    transcode.fail!("boom")

    expect { transcode.complete_piece!(only, segment_durations: [6.0]) }.not_to have_enqueued_job(AssembleTranscodeJob)
  end

  it "fails the media file too when it is the current transcode" do
    transcode.fail!("ffmpeg exploded")

    expect(transcode.reload).to be_failed
    expect(media_file.reload).to have_attributes(status: "failed", failure_reason: "ffmpeg exploded")
  end

  it "fails from a chunk" do
    chunk = add_chunks(1).first
    chunk.fail!("bad frames")

    expect(chunk.reload).to be_failed
    expect(transcode.reload.failure_reason).to include("bad frames")
  end

  it "finishes only from assembling and marks the media file ready" do
    transcode.update!(status: "assembling", duration: 10.0)

    expect(transcode.finish!).to be(true)
    expect(media_file.reload).to have_attributes(status: "ready", hls_key: transcode.master_key, duration: 10.0)
    expect(transcode.finish!).to be(false)
  end

  it "supersedes older transcodes when a new one starts" do
    old = transcode
    newer = media_file.start_transcode!("uploads/#{media_file.id}/y/original.mp4")

    expect(old.reload).to be_superseded
    expect(media_file.reload.current_transcode).to eq(newer)
    expect(old.finish!).to be(false)
  end

  it "counts a chunk start as an attempt" do
    chunk = add_chunks(1).first
    chunk.start!

    expect(chunk.reload).to have_attributes(status: "encoding", attempts: 1)
    expect(chunk.started_at).to be_present
  end
end
```

`spec/models/transcode_fan_in_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

# Real threads on real connections: the fan-in must hold under concurrency,
# which transactional tests can't show (threads wouldn't see each other's rows).
RSpec.describe "Transcode fan-in under concurrency", type: :model do
  self.use_transactional_tests = false

  let(:threads) { 5 }
  let(:pieces_per_thread) { 4 }
  let!(:media_file) { MediaFile.create!(status: "processing") }
  let!(:transcode) do
    t = Transcode.create!(media_file:, source_key: "uploads/x", status: "encoding",
                          pieces_total: threads * pieces_per_thread)
    (threads * pieces_per_thread).times do |i|
      t.chunks.create!(index: i, kind: "video", start_seconds: 0, duration_seconds: Video::SEGMENT_SECONDS)
    end
    t
  end

  after do
    TranscodeChunk.where(transcode_id: transcode.id).delete_all
    media_file.update_columns(current_transcode_id: nil)
    Transcode.where(id: transcode.id).delete_all
    media_file.delete
  end

  it "reports completion exactly once, even with every chunk delivered twice" do
    ids = transcode.chunks.pluck(:id)
    results = Queue.new

    workers = ids.each_slice(pieces_per_thread).map do |slice|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          (slice + slice).each do |id| # every chunk completes twice
            chunk = TranscodeChunk.find(id)
            results << chunk.transcode.complete_piece!(chunk, segment_durations: [Video::SEGMENT_SECONDS.to_f])
          end
        end
      end
    end
    workers.each(&:join)

    outcomes = Array.new(results.size) { results.pop }
    expect(outcomes.count(true)).to eq(1)
    expect(transcode.reload).to have_attributes(pieces_done: transcode.pieces_total, status: "assembling")
  end
end
```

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

  describe "#apply_poster!" do
    it "attaches the poster and runs it through the image pipeline" do
      media_file = MediaFile.create!
      media_file.apply_poster!(Vips::Image.black(320, 180).jpegsave_buffer)
      media_file.reload

      expect(media_file.poster).to be_attached
      expect(media_file.blurhash).to be_present
      expect([media_file.width, media_file.height]).to eq([320, 180])
      expect(media_file.background_color).to be_present
    end
  end
```

- [ ] **Step 3: Run to verify they fail**

Run: `bundle exec rspec spec/models/transcode_spec.rb spec/models/transcode_fan_in_spec.rb spec/models/media_file_spec.rb`
Expected: FAIL with `uninitialized constant Transcode` and `MediaFile::VIDEO_SIZE_LIMIT`

- [ ] **Step 4: Job stubs (replaced in Tasks 9 and 11)**

`app/jobs/plan_transcode_job.rb`:

```ruby
# frozen_string_literal: true

class PlanTranscodeJob < ApplicationJob
  queue_as :default

  def perform(transcode); end
end
```

`app/jobs/assemble_transcode_job.rb`:

```ruby
# frozen_string_literal: true

class AssembleTranscodeJob < ApplicationJob
  queue_as :default

  def perform(transcode); end
end
```

- [ ] **Step 5: Models**

`app/models/transcode.rb`:

```ruby
# frozen_string_literal: true

# One attempt at turning a media file's video into HLS. The row, not the job
# queue, is the source of truth: chunk jobs can be lost or delivered twice,
# and this record (with its chunks) still says exactly what is done.
class Transcode < ApplicationRecord
  STATUSES = %w[planning encoding assembling ready failed superseded].freeze
  ACTIVE = %w[planning encoding assembling].freeze
  # Slices of videos shorter than this go to a higher-weight queue, so a long
  # upload can't hold up short ones.
  PRIORITY_MAX_DURATION = 10.minutes

  belongs_to :media_file
  has_many :chunks, -> { order(:index) }, class_name: "TranscodeChunk", inverse_of: :transcode, dependent: :delete_all

  enum :status, STATUSES.index_by(&:itself), default: "planning"

  def self.slice_seconds = Rails.configuration.x.transcode.slice_seconds

  def queue_name
    duration.to_f < PRIORITY_MAX_DURATION ? "transcode_priority" : "transcode"
  end

  def output_prefix = "media/#{media_file_id}/hls/#{id}/"
  def master_key = "#{output_prefix}#{Video::Playlists::MASTER}"

  # Rebuilds what planning probed, so later stages never probe again.
  def probe_result
    Video::Probe::Result.new(duration:, width:, height:, audio: has_audio, format_name: Video::Probe::PLANNED_FORMAT)
  end

  def video_segment_durations = chunks.video.flat_map(&:segment_durations)
  def audio_segment_durations = chunks.audio.first&.segment_durations || []

  # Marks one piece (a video slice or the audio track) done and bumps the
  # counter in one transaction. The chunk update is guarded, so a duplicate
  # delivery changes nothing; the counter update is a single row write, so
  # PostgreSQL serializes concurrent completers and exactly one sees the total.
  # Returns true only for that one call, which also enqueues assembly.
  def complete_piece!(chunk, segment_durations:)
    last = false
    self.class.transaction do
      now = Time.current
      changed = TranscodeChunk.where(id: chunk.id).where.not(status: "done")
                              .update_all(status: "done", segment_durations:, finished_at: now, error: nil, updated_at: now)
      next if changed.zero?

      # exec_query (not select_one) so the query cache can never answer it.
      row = self.class.connection.exec_query(self.class.sanitize_sql_array([<<~SQL.squish, id]), "Transcode fan-in").first
        UPDATE transcodes SET pieces_done = pieces_done + 1, updated_at = NOW()
        WHERE id = ? RETURNING pieces_done, pieces_total
      SQL
      next unless row["pieces_done"].to_i == row["pieces_total"].to_i

      last = self.class.where(id:, status: "encoding").update_all(status: "assembling", updated_at: now) == 1
    end
    AssembleTranscodeJob.perform_later(self) if last
    last
  end

  def fail!(reason)
    changed = self.class.where(id:, status: ACTIVE)
                        .update_all(status: "failed", failure_reason: reason, finished_at: Time.current, updated_at: Time.current)
    return false if changed.zero?

    reload
    media_file.transcode_failed!(self, reason)
    true
  end

  def finish!
    changed = self.class.where(id:, status: "assembling")
                        .update_all(status: "ready", finished_at: Time.current, updated_at: Time.current)
    return false if changed.zero?

    reload
    media_file.transcode_ready!(self)
    true
  end
end
```

`app/models/transcode_chunk.rb`:

```ruby
# frozen_string_literal: true

# One piece of a transcode: a video time slice, or the whole audio track. A
# job carries only this row's id; the row carries the range and the outcome.
class TranscodeChunk < ApplicationRecord
  belongs_to :transcode

  enum :kind, { video: "video", audio: "audio" }
  enum :status, { pending: "pending", encoding: "encoding", done: "done", failed: "failed" }, default: "pending"

  def start!
    update!(status: "encoding", attempts: attempts + 1, started_at: Time.current, error: nil)
  end

  def fail!(reason)
    update!(status: "failed", error: reason, finished_at: Time.current)
    transcode.fail!("#{kind} piece #{index} failed: #{reason}")
  end

  def job_class = audio? ? EncodeAudioJob : EncodeChunkJob
end
```

(`EncodeChunkJob`/`EncodeAudioJob` are referenced only when `job_class` is called. They're created in Task 10.)

In `app/models/media_file.rb`:

Replace the size constants and their comment with:

```ruby
  # Size caps: 40 MB for images (raised from Mastodon's 16 MB), 20 GB for video
  # (long-form recordings, transcoded in slices, Phase 5), 99 MB for audio.
  IMAGE_SIZE_LIMIT = 40.megabytes
  VIDEO_SIZE_LIMIT = 20.gigabytes
  AUDIO_SIZE_LIMIT = 99.megabytes
```

Below the `has_one_attached :file … end` block, add:

```ruby
  # A frame from the video, shown while processing and before playback.
  has_one_attached :poster

  # Videos move processing → ready (or failed) as their transcode runs.
  # Images and audio are always ready.
  enum :status, { processing: "processing", ready: "ready", failed: "failed" }, default: "ready"

  has_many :transcodes, dependent: :destroy
  belongs_to :current_transcode, class_name: "Transcode", optional: true
```

Add these public methods above `private`:

```ruby
  def video?
    file.attached? && VIDEO_MIME_TYPES.include?(file.blob.content_type)
  end

  # Starts a fresh transcode of the original at source_key. Older attempts are
  # superseded: their jobs exit when they notice, and their output is removed
  # once the new one is ready.
  def start_transcode!(source_key)
    transcode = nil
    transaction do
      transcodes.where(status: Transcode::ACTIVE + ["ready"]).update_all(status: "superseded", updated_at: Time.current)
      transcode = transcodes.create!(source_key:, started_at: Time.current)
      update!(current_transcode: transcode, source_key:, status: "processing", hls_key: nil, failure_reason: nil)
    end
    PlanTranscodeJob.perform_later(transcode)
    transcode
  end

  # The poster goes through the same image pipeline as uploads, so videos get
  # a blurhash, dimensions and background color too.
  def apply_poster!(jpeg_bytes)
    context = MediaProcessing::Context.new(bytes: jpeg_bytes)
    MediaProcessing.image_pipeline.handle(context)

    update!(
      poster: { io: StringIO.new(context.bytes), filename: "poster.jpg", content_type: "image/jpeg" },
      blurhash: context.blurhash, width: context.width, height: context.height,
      background_color: context.background_color
    )
  end

  def transcode_ready!(transcode)
    return unless current_transcode_id == transcode.id

    update!(status: "ready", hls_key: transcode.master_key, duration: transcode.duration, failure_reason: nil)
  end

  def transcode_failed!(transcode, reason)
    return unless current_transcode_id == transcode.id

    update!(status: "failed", failure_reason: reason)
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

- [ ] **Step 6: Run to verify they pass**

Run: `bundle exec rspec spec/models`
Expected: 0 failures

- [ ] **Step 7: Commit**

```bash
git add db/migrate db/schema.rb app/models spec/models app/jobs/plan_transcode_job.rb app/jobs/assemble_transcode_job.rb
git commit -m "Add Transcode and TranscodeChunk with exactly-once fan-in (phase 5a)"
```

---

### Task 9: Start and plan a transcode

**Files:**
- Create: `app/jobs/start_transcode_job.rb`
- Modify: `app/jobs/plan_transcode_job.rb` (replace the stub), `app/models/media_file.rb` (upload hook)
- Test: `spec/jobs/plan_transcode_job_spec.rb`, `spec/jobs/start_transcode_job_spec.rb`, `spec/models/media_file_spec.rb`
- Also create stubs: `app/jobs/encode_chunk_job.rb`, `app/jobs/encode_audio_job.rb` (replaced in Task 10)

**Interfaces:**
- Consumes: `Video::Storage`, `Video::Probe`, `Video::Remuxer`, `Video::PosterExtractor`, `Video::SlicePlan`, `MediaFile#start_transcode!`, `#apply_poster!`, `TranscodeChunk#job_class`.
- Produces:
  - `StartTranscodeJob.perform_later(media_file, blob_id)` (queue `default`): copies the Active Storage blob to `uploads/<id>/<uuid>/<filename>` and calls `start_transcode!`. This is the part-5a bridge; part 5b uploads straight to S3.
  - `PlanTranscodeJob.perform_later(transcode)` (queue `default`): `PlanTranscodeJob::RETRY_ATTEMPTS = 3`.
  - Upload hook: a new video attachment sets `status: "processing"` and enqueues `StartTranscodeJob` after commit.

- [ ] **Step 1: Encode job stubs**

`app/jobs/encode_chunk_job.rb`:

```ruby
# frozen_string_literal: true

class EncodeChunkJob < ApplicationJob
  queue_as :transcode

  def perform(chunk); end
end
```

`app/jobs/encode_audio_job.rb`:

```ruby
# frozen_string_literal: true

class EncodeAudioJob < ApplicationJob
  queue_as :transcode

  def perform(chunk); end
end
```

- [ ] **Step 2: Write the failing specs**

`spec/jobs/plan_transcode_job_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe PlanTranscodeJob, :video_storage, type: :job do
  include ActiveJob::TestHelper

  def plan(clip, content_type: "video/mp4")
    media_file = MediaFile.create!(status: "processing")
    key = "uploads/#{media_file.id}/#{SecureRandom.uuid}/#{VideoClips::FILES.fetch(clip)}"
    video_storage.upload_file(key, VideoClips.path(clip), content_type:)
    transcode = media_file.start_transcode!(key)
    described_class.perform_now(transcode)
    transcode.reload
  end

  it "probes, grabs a poster, writes slice rows plus an audio piece, and enqueues them" do
    transcode = nil

    expect { transcode = plan(:hd) }.to have_enqueued_job(EncodeChunkJob).at_least(:once)
    expected_slices = Video::SlicePlan.call(duration: transcode.duration, slice_seconds: Transcode.slice_seconds).size

    expect(transcode).to have_attributes(status: "encoding", has_audio: true, pieces_total: expected_slices + 1, pieces_done: 0)
    expect([transcode.width, transcode.height]).to eq(VideoClips::SIZES[:hd].values_at(:width, :height))
    expect(transcode.chunks.video.count).to eq(expected_slices)
    expect(transcode.chunks.audio.count).to eq(1)
    expect(enqueued_jobs.count { |j| j[:job] == EncodeAudioJob }).to eq(1)
    expect(transcode.media_file.poster).to be_attached
    expect(transcode.media_file.duration).to be_within(0.1).of(VideoClips::SECONDS)
  end

  it "has no audio piece for a silent video" do
    transcode = plan(:no_audio)

    expect(transcode.chunks.audio).to be_empty
    expect(transcode.pieces_total).to eq(transcode.chunks.video.count)
  end

  it "slices a longer video by slice_seconds" do
    allow(Transcode).to receive(:slice_seconds).and_return(Video::SEGMENT_SECONDS * 2)
    transcode = plan(:long)

    expect(transcode.chunks.video.pluck(:start_seconds))
      .to eq(Video::SlicePlan.call(duration: transcode.duration, slice_seconds: Video::SEGMENT_SECONDS * 2).map(&:first).map(&:to_f))
  end

  it "remuxes a streamed WebM first and slices the mezzanine" do
    transcode = plan(:webm_streamed, content_type: "video/webm")

    expect(transcode.source_key).to end_with(Video::Remuxer::MEZZANINE_NAME)
    expect(video_storage.exist?(transcode.source_key)).to be(true)
    expect(transcode.duration).to be_within(0.2).of(VideoClips::SECONDS)
    expect(transcode).to be_encoding
  end

  it "fails a non-video immediately, without retrying" do
    transcode = nil
    perform_enqueued_jobs(only: described_class) do
      media_file = MediaFile.create!(status: "processing")
      key = "uploads/#{media_file.id}/x/not_video.mp4"
      video_storage.upload_file(key, VideoClips.path(:not_video), content_type: "video/mp4")
      transcode = media_file.start_transcode!(key)
    end

    expect(transcode.reload).to be_failed
    expect(transcode.media_file.reload).to be_failed
    expect(transcode.chunks).to be_empty
  end

  it "does nothing unless the transcode is planning" do
    media_file = MediaFile.create!(status: "processing")
    transcode = media_file.start_transcode!("uploads/#{media_file.id}/missing.mp4")
    transcode.update!(status: "superseded")

    expect { described_class.perform_now(transcode) }.not_to raise_error
    expect(transcode.reload.chunks).to be_empty
  end
end
```

`spec/jobs/start_transcode_job_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe StartTranscodeJob, :video_storage, type: :job do
  include ActiveJob::TestHelper

  def create_video
    MediaFile.create!(file: { io: File.open(VideoClips.path(:short)), filename: "clip.mp4", content_type: "video/mp4" })
  end

  it "copies the upload to video storage and starts a transcode" do
    media_file = create_video

    expect { described_class.perform_now(media_file, media_file.file.blob.id) }.to have_enqueued_job(PlanTranscodeJob)
    media_file.reload
    expect(media_file.source_key).to start_with("uploads/#{media_file.id}/")
    expect(video_storage.read(media_file.source_key).bytesize).to eq(media_file.file.blob.byte_size)
    expect(media_file.current_transcode).to be_planning
  end

  it "does nothing if the file was replaced before it ran" do
    media_file = create_video
    stale_blob_id = media_file.file.blob.id
    media_file.update!(file: { io: File.open(VideoClips.path(:short)), filename: "new.mp4", content_type: "video/mp4" })

    expect { described_class.perform_now(media_file, stale_blob_id) }.not_to have_enqueued_job(PlanTranscodeJob)
  end
end
```

Append to `spec/models/media_file_spec.rb` (add `include ActiveJob::TestHelper` right after `RSpec.describe MediaFile … do` if it isn't there):

```ruby
  describe "video upload hook" do
    def video_upload
      { io: File.open(VideoClips.path(:short)), filename: "clip.mp4", content_type: "video/mp4" }
    end

    it "starts a new video as processing and enqueues StartTranscodeJob with the blob id" do
      media_file = MediaFile.create!(file: video_upload)

      expect(media_file).to be_processing
      expect(StartTranscodeJob).to have_been_enqueued.with(media_file, media_file.file.blob.id)
    end

    it "leaves images ready and enqueues nothing" do
      png = Vips::Image.black(8, 8).pngsave_buffer

      expect { MediaFile.create!(file: { io: StringIO.new(png), filename: "a.png", content_type: "image/png" }) }
        .not_to have_enqueued_job(StartTranscodeJob)
    end

    it "does not enqueue on a save without a new upload" do
      media_file = MediaFile.create!(file: video_upload)

      expect { media_file.update!(description: "hi") }.not_to have_enqueued_job(StartTranscodeJob)
    end
  end
```

- [ ] **Step 3: Run to verify they fail**

Run: `bundle exec rspec spec/jobs/plan_transcode_job_spec.rb spec/jobs/start_transcode_job_spec.rb spec/models/media_file_spec.rb`
Expected: FAIL (`uninitialized constant StartTranscodeJob`, no chunks created, no job enqueued)

- [ ] **Step 4: Implement StartTranscodeJob**

```ruby
# frozen_string_literal: true

# Part-5a bridge: the form upload lands in Active Storage, but slices need the
# original in S3 (presigned range reads). Copies it there, then starts the
# transcode. Part 5b replaces this with direct multipart upload to S3.
class StartTranscodeJob < ApplicationJob
  RETRY_ATTEMPTS = 5

  queue_as :default

  retry_on Video::StorageUnavailable, attempts: RETRY_ATTEMPTS, wait: :polynomially_longer do |job, error|
    job.arguments.first.update!(status: "failed", failure_reason: error.message)
  end

  def perform(media_file, blob_id)
    blob = media_file.file.blob
    return unless blob&.id == blob_id # replaced since; the newer upload has its own job

    key = "uploads/#{media_file.id}/#{SecureRandom.uuid}/#{blob.filename.sanitized}"
    blob.open { |file| Video::Storage.default.upload_file(key, file.path, content_type: blob.content_type) }
    media_file.start_transcode!(key)
  end
end
```

- [ ] **Step 5: Implement PlanTranscodeJob**

Replace `app/jobs/plan_transcode_job.rb`:

```ruby
# frozen_string_literal: true

# Divides a video into slices on paper: probes it (remuxing unindexed
# containers first), grabs the poster, writes one row per slice plus one for
# the audio track, and hands them out. No pixels are encoded here.
class PlanTranscodeJob < ApplicationJob
  RETRY_ATTEMPTS = 3

  queue_as :default

  retry_on Video::TranscodeError, Video::StorageUnavailable,
           attempts: RETRY_ATTEMPTS, wait: :polynomially_longer do |job, error|
    job.arguments.first.fail!(error.message)
  end

  discard_on Video::InvalidInput do |job, error|
    job.arguments.first.fail!(error.message)
  end

  def perform(transcode)
    return unless transcode.planning?

    storage = Video::Storage.default
    first_look = Video::Probe.call(storage.url_for(transcode.source_key), require_duration: false)
    transcode.update!(source_key: remux(storage, transcode.source_key)) if first_look.remux_needed?

    source_url = storage.url_for(transcode.source_key)
    probe = Video::Probe.call(source_url)
    transcode.media_file.apply_poster!(Video::PosterExtractor.call(source_url, duration: probe.duration))

    jobs = write_plan(transcode, probe)
    ActiveJob.perform_all_later(jobs)
  end

  private

  def remux(storage, key)
    mezzanine_key = "#{File.dirname(key)}/#{Video::Remuxer::MEZZANINE_NAME}"
    Dir.mktmpdir("remux") do |dir|
      path = File.join(dir, Video::Remuxer::MEZZANINE_NAME)
      Video::Remuxer.call(storage.url_for(key), path)
      storage.upload_file(mezzanine_key, path, content_type: Video::Remuxer::CONTENT_TYPE)
    end
    mezzanine_key
  end

  # Rows and status change together, so a crash leaves either no plan or a
  # complete one (the sweeper re-runs planning in the first case).
  def write_plan(transcode, probe)
    slices = Video::SlicePlan.call(duration: probe.duration, slice_seconds: Transcode.slice_seconds)
    Transcode.transaction do
      transcode.chunks.delete_all
      pieces = slices.each_with_index.map do |(start, length), index|
        transcode.chunks.create!(index:, kind: "video", start_seconds: start, duration_seconds: length)
      end
      if probe.audio?
        pieces << transcode.chunks.create!(index: slices.size, kind: "audio", start_seconds: 0, duration_seconds: probe.duration)
      end
      transcode.update!(duration: probe.duration, width: probe.width, height: probe.height, has_audio: probe.audio?,
                        pieces_total: pieces.size, pieces_done: 0, status: "encoding")
      transcode.media_file.update!(duration: probe.duration)
      pieces.map { |piece| piece.job_class.new(piece) }
    end
  end
end
```

- [ ] **Step 6: Upload hook**

In `app/models/media_file.rb`, below `before_save :process_image`:

```ruby
  # Video uploads are transcoded in the background. The decision is taken
  # before save (while the pending upload is visible) and the job enqueued
  # after commit, once Active Storage has stored the blob. Its own after_commit
  # is declared earlier (has_one_attached), so it runs first.
  before_save :prepare_video_upload
  after_commit :enqueue_video_start, on: %i[create update]
```

In the `private` section:

```ruby
  def prepare_video_upload
    change = attachment_changes["file"]
    return unless change.is_a?(ActiveStorage::Attached::Changes::CreateOne)

    if VIDEO_MIME_TYPES.include?(change.blob.content_type)
      assign_attributes(status: "processing", hls_key: nil, failure_reason: nil, duration: nil)
      @video_uploaded = true
    else
      assign_attributes(status: "ready", hls_key: nil)
    end
  end

  def enqueue_video_start
    return unless @video_uploaded

    @video_uploaded = false
    StartTranscodeJob.perform_later(self, file.blob.id)
  end
```

- [ ] **Step 7: Run to verify they pass**

Run: `bundle exec rspec spec/jobs spec/models`
Expected: 0 failures

- [ ] **Step 8: Commit**

```bash
git add app/jobs app/models/media_file.rb spec/jobs spec/models/media_file_spec.rb
git commit -m "Plan transcodes into slices on upload (phase 5a)"
```

---

### Task 10: Encode slices and audio

**Files:**
- Modify: `app/jobs/encode_chunk_job.rb`, `app/jobs/encode_audio_job.rb` (replace the stubs)
- Test: `spec/jobs/encode_chunk_job_spec.rb`, `spec/jobs/encode_audio_job_spec.rb`

**Interfaces:**
- Consumes: `Video::ChunkCommand`, `Video::AudioCommand`, `Video::Runner`, `Video::EncoderSelector`, `Video::Playlists.durations`, `Video::SlicePlan.segment_count`, `Video::Storage#url_for` / `#upload_hls_file`, `TranscodeChunk#start!` / `#fail!`, `Transcode#complete_piece!`, `#queue_name`.
- Produces:
  - `EncodeChunkJob.perform_later(chunk)`: queue from `transcode.queue_name`. Constants `RETRY_ATTEMPTS = 3`, `TIMEOUT_FACTOR = 10`, `TIMEOUT_PADDING = 2.minutes`. Uploads `<output_prefix>stream_<name>/seg_*.ts`.
  - `EncodeAudioJob.perform_later(chunk)`: constants `RETRY_ATTEMPTS = 3`, `TIMEOUT_PADDING = 10.minutes`. Uploads `<output_prefix>audio/seg_*.ts`.

- [ ] **Step 1: Write the failing specs**

`spec/jobs/encode_chunk_job_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe EncodeChunkJob, :video_storage, type: :job do
  include ActiveJob::TestHelper

  let(:slice) { Video::SEGMENT_SECONDS * 2 }

  before do
    allow(Video::EncoderSelector).to receive(:call).and_return("libx264")
    allow(Transcode).to receive(:slice_seconds).and_return(slice)
  end

  def planned(clip = :long)
    media_file = MediaFile.create!(status: "processing")
    key = "uploads/#{media_file.id}/#{SecureRandom.uuid}/#{VideoClips::FILES.fetch(clip)}"
    video_storage.upload_file(key, VideoClips.path(clip), content_type: "video/mp4")
    transcode = media_file.start_transcode!(key)
    PlanTranscodeJob.perform_now(transcode)
    transcode.reload
  end

  it "encodes its slice into both renditions with globally numbered segments" do
    transcode = planned
    chunk = transcode.chunks.video.second
    first_index = (chunk.start_seconds / Video::SEGMENT_SECONDS).to_i
    count = Video::SlicePlan.segment_count(chunk.duration_seconds)

    described_class.perform_now(chunk)

    Video::Renditions.for_probe(transcode.probe_result).each do |rendition|
      keys = video_storage.list("#{transcode.output_prefix}#{Video::Playlists.stream_dir(rendition)}/")
      expect(keys.map { File.basename(_1) }).to eq(Array.new(count) { Video.segment_name(first_index + _1) })
    end
    expect(chunk.reload).to have_attributes(status: "done", attempts: 1)
    expect(chunk.segment_durations.size).to eq(count)
    expect(transcode.reload.pieces_done).to eq(1)
  end

  it "goes to the priority queue for a short video" do
    chunk = planned.chunks.video.first

    expect(described_class.new(chunk).queue_name).to eq("transcode_priority")
  end

  it "exits without work when the transcode is no longer encoding (superseded)" do
    transcode = planned
    chunk = transcode.chunks.video.first
    transcode.update!(status: "superseded")
    allow(Video::Runner).to receive(:run!)

    described_class.perform_now(chunk)

    expect(Video::Runner).not_to have_received(:run!)
    expect(chunk.reload).to be_pending
  end

  it "exits without work when the chunk is already done (duplicate delivery)" do
    chunk = planned.chunks.video.first
    chunk.update!(status: "done")
    allow(Video::Runner).to receive(:run!)

    described_class.perform_now(chunk)

    expect(Video::Runner).not_to have_received(:run!)
  end

  it "retries ffmpeg failures, then fails the chunk, transcode and media file" do
    transcode = planned
    chunk = transcode.chunks.video.first
    allow(Video::Runner).to receive(:run!).and_raise(Video::TranscodeError, "encoder exploded")

    perform_enqueued_jobs(only: described_class) { described_class.perform_later(chunk) }

    expect(chunk.reload).to have_attributes(status: "failed", attempts: described_class::RETRY_ATTEMPTS)
    expect(transcode.reload).to be_failed
    expect(transcode.media_file.reload).to have_attributes(status: "failed")
    expect(transcode.failure_reason).to include("encoder exploded")
  end
end
```

`spec/jobs/encode_audio_job_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"
require "open3"

RSpec.describe EncodeAudioJob, :video_storage, type: :job do
  it "encodes the whole audio track once, stereo, and completes its piece" do
    media_file = MediaFile.create!(status: "processing")
    key = "uploads/#{media_file.id}/#{SecureRandom.uuid}/hd.mp4"
    video_storage.upload_file(key, VideoClips.path(:hd), content_type: "video/mp4")
    transcode = media_file.start_transcode!(key)
    PlanTranscodeJob.perform_now(transcode)
    chunk = transcode.reload.chunks.audio.first

    described_class.perform_now(chunk)

    keys = video_storage.list("#{transcode.output_prefix}#{Video::Playlists::AUDIO_DIR}/")
    expect(keys).not_to be_empty
    expect(chunk.reload).to be_done
    expect(chunk.segment_durations.sum).to be_within(0.2).of(VideoClips::SECONDS)

    Dir.mktmpdir do |dir|
      segment = File.join(dir, "seg.ts")
      video_storage.download(keys.first, segment)
      channels, _ = Open3.capture2("ffprobe", "-v", "error", "-show_entries", "stream=channels", "-of", "csv=p=0", segment)
      expect(channels.to_i).to eq(2)
    end
  end
end
```

- [ ] **Step 2: Run to verify they fail**

Run: `bundle exec rspec spec/jobs/encode_chunk_job_spec.rb spec/jobs/encode_audio_job_spec.rb`
Expected: FAIL (the stubs do nothing, so no segments are uploaded)

- [ ] **Step 3: Implement EncodeChunkJob**

Replace `app/jobs/encode_chunk_job.rb`:

```ruby
# frozen_string_literal: true

# Encodes one video slice: a single ffmpeg run reads only this slice's time
# range from the original, encodes every rendition, and the segments are
# uploaded under the transcode's output prefix. Safe to run twice: output keys
# are fixed and the fan-in counts each chunk once.
class EncodeChunkJob < ApplicationJob
  RETRY_ATTEMPTS = 3
  TIMEOUT_FACTOR = 10
  TIMEOUT_PADDING = 2.minutes

  queue_as { arguments.first.transcode.queue_name }

  retry_on Video::TranscodeError, Video::StorageUnavailable,
           attempts: RETRY_ATTEMPTS, wait: :polynomially_longer do |job, error|
    job.arguments.first.fail!(error.message)
  end

  def perform(chunk)
    transcode = chunk.transcode
    return unless transcode.encoding? && !chunk.done?

    chunk.start!
    storage = Video::Storage.default
    Dir.mktmpdir("chunk") do |dir|
      Video::Runner.run!(command(transcode, chunk, storage, dir),
                         timeout: chunk.duration_seconds * TIMEOUT_FACTOR + TIMEOUT_PADDING)
      durations = segment_durations(transcode, chunk, dir)
      Dir.glob(File.join(dir, "stream_*", "*.ts")).sort.each do |path|
        storage.upload_hls_file("#{transcode.output_prefix}#{path.delete_prefix("#{dir}/")}", path)
      end
      transcode.complete_piece!(chunk, segment_durations: durations)
    end
  end

  private

  def command(transcode, chunk, storage, dir)
    Video::ChunkCommand.build(
      input: storage.url_for(transcode.source_key), output_dir: dir,
      start: chunk.start_seconds, duration: chunk.duration_seconds,
      encoder: Video::EncoderSelector.call, probe: transcode.probe_result,
      threads: Rails.configuration.x.transcode.ffmpeg_threads
    )
  end

  # Every rendition cuts at the same forced keyframes, so the first one's
  # playlist speaks for all. A wrong count would break global numbering.
  def segment_durations(transcode, chunk, dir)
    rendition = Video::Renditions.for_probe(transcode.probe_result).first
    playlist = File.join(dir, Video::Playlists.stream_dir(rendition), Video::Playlists::INDEX)
    durations = Video::Playlists.durations(File.read(playlist))
    expected = Video::SlicePlan.segment_count(chunk.duration_seconds)
    return durations if durations.size == expected

    raise Video::TranscodeError, "slice #{chunk.index} produced #{durations.size} segments, expected #{expected}"
  end
end
```

- [ ] **Step 4: Implement EncodeAudioJob**

Replace `app/jobs/encode_audio_job.rb`:

```ruby
# frozen_string_literal: true

# Encodes the whole audio track once (stereo AAC, HLS segments). Audio is
# cheap, and one pass avoids clicks at slice boundaries.
class EncodeAudioJob < ApplicationJob
  RETRY_ATTEMPTS = 3
  TIMEOUT_PADDING = 10.minutes

  queue_as { arguments.first.transcode.queue_name }

  retry_on Video::TranscodeError, Video::StorageUnavailable,
           attempts: RETRY_ATTEMPTS, wait: :polynomially_longer do |job, error|
    job.arguments.first.fail!(error.message)
  end

  def perform(chunk)
    transcode = chunk.transcode
    return unless transcode.encoding? && !chunk.done?

    chunk.start!
    storage = Video::Storage.default
    Dir.mktmpdir("audio") do |dir|
      audio_dir = File.join(dir, Video::Playlists::AUDIO_DIR)
      FileUtils.mkdir_p(audio_dir)
      Video::Runner.run!(Video::AudioCommand.build(input: storage.url_for(transcode.source_key), output_dir: dir),
                         timeout: chunk.duration_seconds + TIMEOUT_PADDING)
      durations = Video::Playlists.durations(File.read(File.join(audio_dir, Video::Playlists::INDEX)))
      Dir.glob(File.join(audio_dir, "*.ts")).sort.each do |path|
        storage.upload_hls_file("#{transcode.output_prefix}#{Video::Playlists::AUDIO_DIR}/#{File.basename(path)}", path)
      end
      transcode.complete_piece!(chunk, segment_durations: durations)
    end
  end
end
```

- [ ] **Step 5: Run to verify they pass**

Run: `bundle exec rspec spec/jobs/encode_chunk_job_spec.rb spec/jobs/encode_audio_job_spec.rb`
Expected: 0 failures

- [ ] **Step 6: Commit**

```bash
git add app/jobs/encode_chunk_job.rb app/jobs/encode_audio_job.rb spec/jobs/encode_chunk_job_spec.rb spec/jobs/encode_audio_job_spec.rb
git commit -m "Encode video slices and the audio track (phase 5a)"
```

---

### Task 11: Assemble, verify, finish and clean up

**Files:**
- Create: `app/services/video/verifier.rb`, `app/jobs/cleanup_transcode_job.rb`
- Modify: `app/jobs/assemble_transcode_job.rb` (replace the stub)
- Test: `spec/services/video/verifier_spec.rb`, `spec/jobs/assemble_transcode_job_spec.rb`

**Interfaces:**
- Consumes: `Video::Playlists`, `Video::Renditions`, `Video::Storage`, `Transcode#finish!` / `#fail!` / `#video_segment_durations` / `#audio_segment_durations`.
- Produces:
  - `Video::Verifier.call(transcode, storage:)`: raises `Video::VerificationError`. `DURATION_TOLERANCE = 0.5`.
  - `AssembleTranscodeJob.perform_later(transcode)` (queue `default`): `RETRY_ATTEMPTS = 3`. Writes the playlists (master last), verifies, finishes, tags the original(s) with `Storage::TRANSCODED_TAG`, and enqueues cleanup of superseded transcodes.
  - `CleanupTranscodeJob.perform_later(transcode)` (queue `maintenance`): deletes the transcode's output prefix unless it's the current ready one.

- [ ] **Step 1: Write the failing specs**

`spec/services/video/verifier_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe Video::Verifier, :video_storage do
  let(:seg) { Video::SEGMENT_SECONDS.to_f }
  let(:media_file) { MediaFile.create!(status: "processing") }
  let(:transcode) do
    t = media_file.start_transcode!("uploads/#{media_file.id}/x.mp4")
    t.update!(status: "assembling", duration: seg * 2, width: 1280, height: 720, has_audio: true, pieces_total: 2, pieces_done: 2)
    t.chunks.create!(index: 0, kind: "video", start_seconds: 0, duration_seconds: seg * 2, status: "done", segment_durations: [seg, seg])
    t.chunks.create!(index: 1, kind: "audio", start_seconds: 0, duration_seconds: seg * 2, status: "done", segment_durations: [seg, seg])
    t
  end

  def publish(video_segments: 2, audio_segments: 2, master: true)
    prefix = transcode.output_prefix
    video_segments.times { |i| video_storage.put_hls("#{prefix}stream_720p/#{Video.segment_name(i)}", "ts") }
    audio_segments.times { |i| video_storage.put_hls("#{prefix}audio/#{Video.segment_name(i)}", "ts") }
    video_storage.put_hls("#{prefix}stream_720p/index.m3u8", "#EXTM3U\n")
    video_storage.put_hls("#{prefix}audio/index.m3u8", "#EXTM3U\n")
    video_storage.put_hls(transcode.master_key, "#EXTM3U\n") if master
  end

  it "passes complete output" do
    publish

    expect { described_class.call(transcode, storage: video_storage) }.not_to raise_error
  end

  it "fails on a missing segment" do
    publish(video_segments: 1)

    expect { described_class.call(transcode, storage: video_storage) }.to raise_error(Video::VerificationError, /720p/)
  end

  it "fails when video duration drifts from the source" do
    publish
    transcode.update!(duration: seg * 2 + described_class::DURATION_TOLERANCE * 2)

    expect { described_class.call(transcode, storage: video_storage) }.to raise_error(Video::VerificationError, /duration/)
  end

  it "fails when the master playlist is missing" do
    publish(master: false)

    expect { described_class.call(transcode, storage: video_storage) }.to raise_error(Video::VerificationError, /master/)
  end
end
```

`spec/jobs/assemble_transcode_job_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"

RSpec.describe AssembleTranscodeJob, :video_storage, type: :job do
  include ActiveJob::TestHelper

  before do
    allow(Video::EncoderSelector).to receive(:call).and_return("libx264")
    allow(Transcode).to receive(:slice_seconds).and_return(Video::SEGMENT_SECONDS * 2)
  end

  # Runs plan + every piece, which leaves the transcode assembling with
  # AssembleTranscodeJob enqueued (not yet performed).
  def encoded(clip = :long)
    media_file = MediaFile.create!(status: "processing")
    key = "uploads/#{media_file.id}/#{SecureRandom.uuid}/#{VideoClips::FILES.fetch(clip)}"
    video_storage.upload_file(key, VideoClips.path(clip), content_type: "video/mp4")
    transcode = media_file.start_transcode!(key)
    PlanTranscodeJob.perform_now(transcode)
    transcode.reload.chunks.each { |chunk| chunk.job_class.perform_now(chunk) }
    transcode.reload
  end

  it "writes playlists, verifies, marks ready and tags the original" do
    transcode = encoded
    expect(transcode).to be_assembling

    described_class.perform_now(transcode)

    media_file = transcode.media_file.reload
    expect(transcode.reload).to be_ready
    expect(media_file).to have_attributes(status: "ready", hls_key: transcode.master_key)
    expect(video_storage.read(transcode.master_key)).to include("#EXT-X-STREAM-INF", Video::Playlists::AUDIO_GROUP)
    expect(video_storage.tags(transcode.source_key)).to eq(Video::Storage::TRANSCODED_TAG)
  end

  it "fails without tagging when verification fails" do
    transcode = encoded
    video_storage.delete_prefix("#{transcode.output_prefix}stream_")

    described_class.perform_now(transcode)

    expect(transcode.reload).to be_failed
    expect(transcode.failure_reason).to be_present
    expect(video_storage.tags(transcode.source_key)).to be_empty
  end

  it "removes superseded attempts' output once the new one is ready" do
    old = encoded(:short)
    described_class.perform_now(old)
    newer = old.media_file.start_transcode!(old.source_key)
    PlanTranscodeJob.perform_now(newer)
    newer.reload.chunks.each { |chunk| chunk.job_class.perform_now(chunk) }

    perform_enqueued_jobs(only: CleanupTranscodeJob) { described_class.perform_now(newer.reload) }

    expect(video_storage.list(old.output_prefix)).to be_empty
    expect(video_storage.exist?(newer.master_key)).to be(true)
  end

  it "does nothing unless assembling" do
    transcode = encoded
    transcode.update!(status: "superseded")

    described_class.perform_now(transcode)

    expect(video_storage.exist?(transcode.master_key)).to be(false)
  end
end
```

- [ ] **Step 2: Run to verify they fail**

Run: `bundle exec rspec spec/services/video/verifier_spec.rb spec/jobs/assemble_transcode_job_spec.rb`
Expected: FAIL (`uninitialized constant Video::Verifier`; the stub does nothing)

- [ ] **Step 3: Implement the verifier**

`app/services/video/verifier.rb`:

```ruby
# frozen_string_literal: true

module Video
  # Checks the published output before a video is marked ready. After this,
  # the original is deleted (lifecycle rule), so the HLS output must be
  # complete: every segment present in every rendition, durations matching the
  # source, playlists in place.
  class Verifier
    DURATION_TOLERANCE = 0.5

    def self.call(transcode, storage:) = new(transcode, storage).call

    def initialize(transcode, storage)
      @transcode = transcode
      @storage = storage
      @prefix = transcode.output_prefix
    end

    def call
      video = @transcode.video_segment_durations
      Renditions.for_probe(@transcode.probe_result).each do |rendition|
        dir = "#{@prefix}#{Playlists.stream_dir(rendition)}/"
        segments = @storage.list(dir).count { |key| key.end_with?(".ts") }
        fail!("#{rendition.name}: #{segments} segments, expected #{video.size}") unless segments == video.size
        fail!("#{rendition.name}: playlist missing") unless @storage.exist?("#{dir}#{Playlists::INDEX}")
      end
      check_duration("video", video.sum)

      if @transcode.has_audio
        check_duration("audio", @transcode.audio_segment_durations.sum)
        fail!("audio: playlist missing") unless @storage.exist?("#{@prefix}#{Playlists::AUDIO_DIR}/#{Playlists::INDEX}")
      end
      fail!("master playlist missing") unless @storage.exist?(@transcode.master_key)
    end

    private

    def check_duration(label, total)
      return if (total - @transcode.duration).abs <= DURATION_TOLERANCE

      fail!("#{label} duration #{total.round(2)}s vs source #{@transcode.duration.round(2)}s")
    end

    def fail!(message) = raise(VerificationError, message)
  end
end
```

- [ ] **Step 4: Implement AssembleTranscodeJob and CleanupTranscodeJob**

Replace `app/jobs/assemble_transcode_job.rb`:

```ruby
# frozen_string_literal: true

# Joins the pieces: writes each rendition's playlist from the recorded segment
# durations, the audio playlist, and the master last. Then verifies, marks the
# video ready, tags the original for lifecycle deletion, and cleans up
# superseded attempts.
class AssembleTranscodeJob < ApplicationJob
  RETRY_ATTEMPTS = 3

  queue_as :default

  retry_on Video::StorageUnavailable, attempts: RETRY_ATTEMPTS, wait: :polynomially_longer do |job, error|
    job.arguments.first.fail!(error.message)
  end

  # Broken output won't fix itself; keep the original (untagged) for a look.
  discard_on Video::VerificationError do |job, error|
    job.arguments.first.fail!("verification failed: #{error.message}")
  end

  def perform(transcode)
    return unless transcode.assembling?

    storage = Video::Storage.default
    write_playlists(transcode, storage)
    Video::Verifier.call(transcode, storage:)
    return unless transcode.finish!

    [transcode.source_key, transcode.media_file.source_key].compact.uniq.each do |key|
      storage.tag(key, Video::Storage::TRANSCODED_TAG)
    end
    transcode.media_file.transcodes.superseded.find_each { |old| CleanupTranscodeJob.perform_later(old) }
  end

  private

  def write_playlists(transcode, storage)
    probe = transcode.probe_result
    renditions = Video::Renditions.for_probe(probe)
    prefix = transcode.output_prefix
    media = Video::Playlists.media(transcode.video_segment_durations)

    renditions.each do |rendition|
      storage.put_hls("#{prefix}#{Video::Playlists.stream_dir(rendition)}/#{Video::Playlists::INDEX}", media)
    end
    if probe.audio?
      audio = Video::Playlists.media(transcode.audio_segment_durations)
      storage.put_hls("#{prefix}#{Video::Playlists::AUDIO_DIR}/#{Video::Playlists::INDEX}", audio)
    end
    storage.put_hls(transcode.master_key, Video::Playlists.master(renditions, probe))
  end
end
```

`app/jobs/cleanup_transcode_job.rb`:

```ruby
# frozen_string_literal: true

# Deletes an old attempt's HLS output. Never touches the attempt that is
# currently being played.
class CleanupTranscodeJob < ApplicationJob
  queue_as :maintenance

  def perform(transcode)
    return if transcode.ready? && transcode.media_file.current_transcode_id == transcode.id

    Video::Storage.default.delete_prefix(transcode.output_prefix)
  end
end
```

- [ ] **Step 5: Run to verify they pass**

Run: `bundle exec rspec spec/services/video/verifier_spec.rb spec/jobs/assemble_transcode_job_spec.rb`
Expected: 0 failures

- [ ] **Step 6: Commit**

```bash
git add app/services/video/verifier.rb app/jobs/assemble_transcode_job.rb app/jobs/cleanup_transcode_job.rb spec/services/video/verifier_spec.rb spec/jobs/assemble_transcode_job_spec.rb
git commit -m "Assemble, verify and finish transcodes (phase 5a)"
```

---

### Task 12: Sweeper for lost work

**Files:**
- Create: `app/jobs/sweep_stuck_transcodes_job.rb`
- Modify: `config/schedule.yml`
- Test: `spec/jobs/sweep_stuck_transcodes_job_spec.rb`

**Interfaces:**
- Consumes: `TranscodeChunk#job_class` / `#fail!`, `Transcode#queue_name`, `Sidekiq::Queue#latency`.
- Produces: `SweepStuckTranscodesJob` (queue `maintenance`, every 5 minutes). Constants `MAX_ATTEMPTS = 5`, `ENCODE_FACTOR = 10`, `ENCODE_PADDING = 5.minutes`, `PENDING_GRACE = 10.minutes`, `STAGE_TIMEOUT = 15.minutes`. `.encoding_deadline(chunk)`.

- [ ] **Step 1: Write the failing spec**

```ruby
# frozen_string_literal: true

require "rails_helper"
require "sidekiq/api"

RSpec.describe SweepStuckTranscodesJob, type: :job do
  include ActiveJob::TestHelper

  let(:latency) { 0 }
  let(:media_file) { MediaFile.create!(status: "processing") }
  let(:transcode) do
    t = media_file.start_transcode!("uploads/x.mp4")
    t.update!(status: "encoding", duration: Video::SEGMENT_SECONDS * 10, pieces_total: 1)
    t
  end

  before do
    allow(Sidekiq::Queue).to receive(:new).and_return(instance_double(Sidekiq::Queue, latency:))
  end

  def chunk(status:, attempts: 1, kind: "video", started_ago: nil, updated_ago: 0)
    c = transcode.chunks.create!(index: transcode.chunks.count, kind:, start_seconds: 0,
                                 duration_seconds: Video::SEGMENT_SECONDS * 10, status:, attempts:,
                                 started_at: started_ago&.ago)
    c.update_columns(updated_at: updated_ago.ago)
    c
  end

  it "re-enqueues an encoding chunk past its deadline" do
    deadline = described_class.encoding_deadline(TranscodeChunk.new(duration_seconds: Video::SEGMENT_SECONDS * 10))
    stuck = chunk(status: "encoding", started_ago: deadline + 1.minute)

    expect { described_class.perform_now }.to have_enqueued_job(EncodeChunkJob).with(stuck)
  end

  it "leaves an encoding chunk within its deadline alone" do
    chunk(status: "encoding", started_ago: 1.minute)

    expect { described_class.perform_now }.not_to have_enqueued_job(EncodeChunkJob)
  end

  it "re-enqueues a pending chunk only when it is older than queue latency + grace" do
    lost = chunk(status: "pending", updated_ago: described_class::PENDING_GRACE + 1.minute)
    chunk(status: "pending", updated_ago: described_class::PENDING_GRACE - 1.minute)

    expect { described_class.perform_now }.to have_enqueued_job(EncodeChunkJob).with(lost).exactly(:once)
  end

  context "with a long queue backlog" do
    let(:latency) { (described_class::PENDING_GRACE * 3).to_i }

    it "doesn't treat chunks that are just waiting in line as lost" do
      chunk(status: "pending", updated_ago: described_class::PENDING_GRACE * 2)

      expect { described_class.perform_now }.not_to have_enqueued_job(EncodeChunkJob)
    end
  end

  it "re-enqueues audio pieces with the audio job" do
    audio = chunk(status: "pending", kind: "audio", updated_ago: described_class::PENDING_GRACE + 1.minute)

    expect { described_class.perform_now }.to have_enqueued_job(EncodeAudioJob).with(audio)
  end

  it "fails a chunk that reached MAX_ATTEMPTS" do
    stuck = chunk(status: "encoding", attempts: described_class::MAX_ATTEMPTS, started_ago: 1.day)

    expect { described_class.perform_now }.not_to have_enqueued_job(EncodeChunkJob)
    expect(stuck.reload).to be_failed
    expect(transcode.reload).to be_failed
  end

  it "re-runs planning and assembly that stalled" do
    planning = media_file.start_transcode!("uploads/y.mp4")
    planning.update_columns(updated_at: (described_class::STAGE_TIMEOUT + 1.minute).ago)
    other = MediaFile.create!(status: "processing").start_transcode!("uploads/z.mp4")
    other.update_columns(status: "assembling", updated_at: (described_class::STAGE_TIMEOUT + 1.minute).ago)

    expect { described_class.perform_now }
      .to have_enqueued_job(PlanTranscodeJob).with(planning).and have_enqueued_job(AssembleTranscodeJob).with(other)
  end

  it "ignores chunks of transcodes that aren't encoding" do
    chunk(status: "pending", updated_ago: 1.day)
    transcode.update!(status: "superseded")

    expect { described_class.perform_now }.not_to have_enqueued_job(EncodeChunkJob)
  end
end
```

- [ ] **Step 2: Run to verify it fails**

Run: `bundle exec rspec spec/jobs/sweep_stuck_transcodes_job_spec.rb`
Expected: FAIL with `uninitialized constant SweepStuckTranscodesJob`

- [ ] **Step 3: Implement**

`app/jobs/sweep_stuck_transcodes_job.rb`:

```ruby
# frozen_string_literal: true

require "sidekiq/api"

# Recovers work the queue lost: a worker killed mid-slice, or a job dropped by
# a Redis failover. The database says what should be happening; anything
# stuck past its deadline is handed out again (or failed after MAX_ATTEMPTS).
# Runs every 5 minutes (config/schedule.yml).
class SweepStuckTranscodesJob < ApplicationJob
  MAX_ATTEMPTS = 5
  ENCODE_FACTOR = 10
  ENCODE_PADDING = 5.minutes
  PENDING_GRACE = 10.minutes
  STAGE_TIMEOUT = 15.minutes

  queue_as :maintenance

  def self.encoding_deadline(chunk)
    (chunk.duration_seconds * ENCODE_FACTOR).seconds + ENCODE_PADDING
  end

  def perform
    sweep_chunks
    sweep_stage("planning", PlanTranscodeJob)
    sweep_stage("assembling", AssembleTranscodeJob)
  end

  private

  def sweep_chunks
    TranscodeChunk.where(status: %w[pending encoding]).joins(:transcode).merge(Transcode.encoding)
                  .includes(:transcode).find_each do |chunk|
      next unless stuck?(chunk)

      if chunk.attempts >= MAX_ATTEMPTS
        chunk.fail!("gave up after #{MAX_ATTEMPTS} attempts")
      else
        chunk.touch
        chunk.job_class.perform_later(chunk)
      end
    end
  end

  # A pending chunk may simply be waiting in a long queue, so it only counts as
  # lost once it is older than the queue's current wait plus a grace period.
  def stuck?(chunk)
    if chunk.encoding?
      chunk.started_at.nil? || chunk.started_at < self.class.encoding_deadline(chunk).ago
    else
      chunk.updated_at < (queue_latency(chunk.transcode.queue_name).seconds + PENDING_GRACE).ago
    end
  end

  def queue_latency(name)
    (@latency ||= {})[name] ||= Sidekiq::Queue.new(name).latency
  end

  def sweep_stage(status, job_class)
    Transcode.where(status:).where(updated_at: ...STAGE_TIMEOUT.ago).find_each do |transcode|
      transcode.touch
      job_class.perform_later(transcode)
    end
  end
end
```

- [ ] **Step 4: Schedule it**

Replace `config/schedule.yml`:

```yaml
# Recurring jobs, loaded by sidekiq-cron when Sidekiq starts.
sweep_stuck_transcodes:
  cron: "*/5 * * * *"
  class: "SweepStuckTranscodesJob"
  queue: maintenance
  active_job: true
```

Run: `ruby -ryaml -e 'p YAML.load_file("config/schedule.yml").dig("sweep_stuck_transcodes", "cron")'`
Expected: `"*/5 * * * *"`

- [ ] **Step 5: Run to verify it passes**

Run: `bundle exec rspec spec/jobs/sweep_stuck_transcodes_job_spec.rb`
Expected: 0 failures

- [ ] **Step 6: Commit**

```bash
git add app/jobs/sweep_stuck_transcodes_job.rb config/schedule.yml spec/jobs/sweep_stuck_transcodes_job_spec.rb
git commit -m "Sweep and recover stuck transcode work every 5 minutes (phase 5a)"
```

---

### Task 13: Show transcoding status in the header component

**Files:**
- Create: `app/views/media_files/_media.html.erb`
- Modify: `app/components/current_user_component.html.erb`
- Test: `spec/components/current_user_component_spec.rb`

**Interfaces:**
- Consumes: `MediaFile#video?`, `#processing?`, `#ready?`, `#failed?`, `#poster`, `#failure_reason`, `#blurhash`.
- Produces: the partial `media_files/_media` (local `media_file`). Part 5b adds the player to its ready branch.

Today the component calls `file.variant(:small)` on any attachment, which raises for videos. The partial only builds variants for images.

- [ ] **Step 1: Write the failing specs**

Append inside the top-level `describe` of `spec/components/current_user_component_spec.rb`:

```ruby
  context "with a video" do
    let(:user) { User.create!(email: "video@example.com", password: "password123", confirmed_at: Time.current) }
    let!(:media_file) do
      MediaFile.create!(user:, file: { io: File.open(VideoClips.path(:short)), filename: "c.mp4", content_type: "video/mp4" })
    end

    it "shows Processing… while transcoding" do
      render_inline(described_class.new(current_user: user))

      expect(page).to have_text("Processing…")
    end

    it "shows the video is ready" do
      media_file.update_columns(status: "ready")

      render_inline(described_class.new(current_user: user))

      expect(page).to have_text("Ready to play")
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
Expected: FAIL (`ActiveStorage::InvariableError` from `variant(:small)` on a video)

- [ ] **Step 3: Partial**

`app/views/media_files/_media.html.erb`:

```erb
<%# Renders an attached media file by kind and state. Videos show their poster
    (once planning has grabbed it) and their transcoding status; part 5b adds
    the player. data-blurhash carries the placeholder for a client decoder. %>
<% if media_file.file.attached? %>
  <% if media_file.video? %>
    <%= image_tag media_file.poster, data: { blurhash: media_file.blurhash } if media_file.poster.attached? %>
    <% if media_file.processing? %>
      <p class="media-processing">Processing…</p>
    <% elsif media_file.failed? %>
      <p class="media-failed">This video couldn't be processed.</p>
      <p class="media-failure-reason"><%= media_file.failure_reason %></p>
    <% else %>
      <p class="media-ready">Ready to play</p>
    <% end %>
  <% elsif MediaFile::IMAGE_MIME_TYPES.include?(media_file.file.blob.content_type) %>
    <%= image_tag media_file.file.variant(:small), data: { blurhash: media_file.blurhash } %>
  <% end %>
<% end %>
```

In `app/components/current_user_component.html.erb`, replace the two-line comment and the `image_tag …` line with:

```erb
  <%= render "media_files/media", media_file: @media_file %>
```

- [ ] **Step 4: Run to verify it passes**

Run: `bundle exec rspec spec/components/current_user_component_spec.rb`
Expected: 0 failures

- [ ] **Step 5: Commit**

```bash
git add app/views/media_files/_media.html.erb app/components/current_user_component.html.erb spec/components/current_user_component_spec.rb
git commit -m "Show video transcoding status in the header (phase 5a)"
```

---

### Task 14: End-to-end check

**Files:**
- Test: `spec/system_flows/chunked_transcoding_spec.rb`

**Interfaces:**
- Consumes: everything above.

- [ ] **Step 1: Write the end-to-end spec**

`spec/system_flows/chunked_transcoding_spec.rb`:

```ruby
# frozen_string_literal: true

require "rails_helper"
require "open3"

# Upload → start → plan → slices + audio → assemble, all inline, against
# RustFS. Then the published HLS is downloaded and checked as one stream.
RSpec.describe "Chunked transcoding end to end", :video_storage do
  include ActiveJob::TestHelper

  # Two segments per slice: the 30-second clip becomes 3 slices (12, 12, 6).
  let(:slice_seconds) { Video::SEGMENT_SECONDS * 2 }

  before do
    allow(Transcode).to receive(:slice_seconds).and_return(slice_seconds)
    allow(Video::EncoderSelector).to receive(:call).and_return("libx264")
  end

  def upload(clip, content_type:)
    media_file = nil
    perform_enqueued_jobs do
      media_file = MediaFile.create!(file: { io: File.open(VideoClips.path(clip)), filename: VideoClips::FILES.fetch(clip), content_type: })
    end
    media_file.reload
  end

  def frame_count(source)
    out, _ = Open3.capture2("ffprobe", "-v", "error", "-count_frames", "-select_streams", "v:0",
                            "-show_entries", "stream=nb_read_frames", "-of", "csv=p=0", source.to_s)
    out.to_i
  end

  def download_hls(transcode, dir)
    video_storage.list(transcode.output_prefix).each do |key|
      video_storage.download(key, File.join(dir, key.delete_prefix(transcode.output_prefix)))
    end
    File.join(dir, Video::Playlists::MASTER)
  end

  it "joins the slices into a stream with exactly the source's frames, in sync with audio" do
    media_file = upload(:long, content_type: "video/mp4")
    transcode = media_file.current_transcode

    expect(media_file).to be_ready
    expect(transcode.chunks.video.count).to eq(Video::SlicePlan.call(duration: transcode.duration, slice_seconds:).size)
    expect(video_storage.tags(transcode.source_key)).to eq(Video::Storage::TRANSCODED_TAG)

    Dir.mktmpdir do |dir|
      master = download_hls(transcode, dir)
      expect(frame_count(master)).to eq(frame_count(VideoClips.path(:long)))
      expect(transcode.audio_segment_durations.sum).to be_within(Video::Verifier::DURATION_TOLERANCE).of(transcode.duration)
    end
  end

  it "handles a browser-recorded WebM through the remux fallback" do
    media_file = upload(:webm_streamed, content_type: "video/webm")

    expect(media_file).to be_ready
    expect(media_file.current_transcode.source_key).to end_with(Video::Remuxer::MEZZANINE_NAME)
  end
end
```

- [ ] **Step 2: Run it**

Run: `bundle exec rspec spec/system_flows/chunked_transcoding_spec.rb`
Expected: 2 examples, 0 failures (roughly 20–60 s; these are real encodes)

If the frame count differs, **stop and report the numbers.** Don't loosen the assertion; it's the check that proves the slices join seamlessly.

- [ ] **Step 3: Full suite and linters**

Run: `bundle exec rspec && bin/rubocop && bin/brakeman -q --no-pager`
Expected: 0 failures, no offenses, no new warnings

- [ ] **Step 4: Commit**

```bash
git add spec/system_flows/chunked_transcoding_spec.rb
git commit -m "Add end-to-end chunked transcoding spec (phase 5a)"
```

- [ ] **Step 5: Manual run with Tears of Steel**

```bash
docker compose up -d
bin/rails video_storage:setup
bundle exec sidekiq          # terminal 1
bin/dev                      # terminal 2
```

Sign in at http://localhost:3000 and upload `~/Downloads/ffmpeg/tears_of_steel/tears_of_steel_720p.mov` with the header form.

Expected:
- The header shows "Processing…" and then the poster.
- The Sidekiq log shows `StartTranscodeJob`, `PlanTranscodeJob`, 13 × `EncodeChunkJob` (734 s ÷ 60 s), 1 × `EncodeAudioJob`, then `AssembleTranscodeJob`.
- After a reload, the header shows "Ready to play".

Check the published stream plays:

```bash
bin/rails runner '
  t = MediaFile.order(:id).last.current_transcode
  p t.slice(:status, :duration, :pieces_total, :pieces_done)
  dir = "tmp/hls-check"; FileUtils.rm_rf(dir)
  s = Video::Storage.default
  s.list(t.output_prefix).each { |k| s.download(k, File.join(dir, k.delete_prefix(t.output_prefix))) }
  puts File.read(File.join(dir, "master.m3u8"))'
cd tmp/hls-check && python3 -m http.server 8090
```
Open http://localhost:8090/master.m3u8 in Safari (native HLS). Expected: plays from start to end, with no stutter or audio click at the minute marks. Stop the server with Ctrl-C and delete `tmp/hls-check`.

Report the wall-clock time from upload to ready, and the encoder chosen (`bin/rails runner 'p Video::EncoderSelector.call'`).
