# Embeddings service: transcript ingestion and deletion

Date: 2026-09-30
Status: draft for review

## Goal

Every video's finished transcript becomes searchable text embedded into a vector
database, so an LLM can later retrieve the right moment of the right video for a
question ("where does the lecture cover X?"). This spec covers only **ingestion**
(turning a finished transcript into embeddings) and **deletion** (removing them
when a video is replaced). Answering search queries against these embeddings is
a separate, later phase — building it now would be premature, since there is
nothing yet that needs to call it.

## Where this lives

A new service, in the same repo as the Rails app: `embeddings-service/` (Python,
FastAPI). Not a separate repository — this keeps one `docker compose up` able to
start everything, and one git history to reason about, at the cost of mixing two
languages in one repo, which is an acceptable tradeoff at this size.

Even though this phase has no HTTP endpoints beyond a health check, the service
is scaffolded as a real FastAPI app from the start, because the search endpoint
(next phase) will need that shape anyway.

## What already exists (built on the `rabbitmq-transcript-events` work; not
## re-specified here)

- A durable topic exchange, `cohortly.events`, in RabbitMQ.
- Rails publishes `transcript.ready` to it once `EncodeAudioJob` finishes
  writing a video's captions, via `Video::TranscriptEvents.publish` and
  `NotifyTranscriptReadyJob`. Event body:
  ```json
  { "media_file_id": 42, "transcode_id": 7, "language": "en-US",
    "captions_url": "https://.../subs/captions.vtt?X-Amz-...&Expires=..." }
  ```
  `captions_url` is a presigned link (currently 6 hour expiry); this service must
  fetch it promptly after receiving the event rather than holding onto it.
- `Video::TranscriptEvents` declares the exchange and a durable queue per
  routing key idempotently on every publish, so a message is never silently
  dropped even if nothing is consuming yet.

## New in this spec

### 1. RabbitMQ topology (retry and dead-lettering)

Two durable queues, both bound to `cohortly.events`:

| Queue | Routing key | Consumed by |
|---|---|---|
| `transcript_ready` | `transcript.ready` | ingestion handler |
| `transcript_deleted` | `transcript.deleted` | deletion handler |

Both queues use the same retry topology, so a transient failure (Google's API
briefly erroring, Qdrant briefly unreachable) doesn't drop work and doesn't spin
in a tight failure loop:

```
transcript_ready (main queue)
  args: x-dead-letter-exchange = "cohortly.retry"

cohortly.retry (exchange, fanout) → transcript_ready.retry (queue)
  args: x-message-ttl = 30000 (30s), x-dead-letter-exchange = "" (default),
        x-dead-letter-routing-key = "transcript.ready"
  → after 30s, RabbitMQ dead-letters it again, straight back into the main queue
```

On arrival at the main queue, the consumer reads the message's `x-death` header
(RabbitMQ appends one entry per dead-letter hop, with a count). If a message has
already been through this cycle **5 times**, it is nacked without requeue into a
final, non-retrying dead-letter queue (`transcript_ready.dead`) instead of being
cycled again — it sits there for manual inspection. `transcript_deleted` gets
the identical topology (`transcript_deleted.retry`, `transcript_deleted.dead`),
for consistency, even though deletion failures are expected to be rare and cheap
to retry.

### 2. Qdrant collection

One collection, `transcript_cues`. One point per subtitle cue (not grouped into
larger windows — see "Chunking strategy" below for why).

```
point:
  id: deterministic — uuid5(NAMESPACE, "{media_file_id}:{sequence_index}")
  vector: the cue's embedding (see "Embedding model" below for dimensions)
  payload:
    media_file_id: int
    transcode_id: int
    sequence_index: int   # 0, 1, 2... in the order cues appear in the VTT
    text: string
    start: float           # seconds, from the video's start
    end: float
```

The deterministic ID is the foundation everything else builds on: writing the
same cue twice (a redelivered message, a retried piece) always overwrites the
same point rather than duplicating it. `sequence_index` is assigned once, from
the cue's position when the VTT is parsed — before any embedding or writing
happens — so cues can be embedded and written in any order, including
concurrently, without affecting correctness. A cue's neighbors are found by
querying `media_file_id` + `sequence_index ± 1`, not by a stored pointer.

### 3. Chunking strategy: per-cue, not grouped windows

`Video::Captions` already groups words into subtitle-sized cues (a few seconds,
~42 characters). Rather than re-grouping several cues into a larger ~30-60s
window at ingestion time, each cue is embedded individually, at its own fine
grain. This defers the "how much context does a search result need" decision to
the search phase (not yet built): a matched cue can be expanded outward to
neighboring cues then, using `sequence_index`, without needing to re-embed
anything. This is sometimes called "sentence-window" or "small-to-big"
retrieval. The tradeoff, accepted here: a single short cue's embedding carries
less standalone meaning than a merged paragraph would — acceptable because
context expansion happens at query time instead.

### 4. Embedding model

Google's embedding API (reusing `GOOGLE_API_KEY`, already configured for
Speech-to-Text), model `text-embedding-004`. Output dimensionality (default 768)
is confirmed against Google's current API docs at implementation time, since
embedding APIs occasionally add configurable output sizes — whatever is chosen
must match the Qdrant collection's configured vector size exactly.

### 5. Ingestion flow (`transcript.ready` handler)

```
1. Receive { media_file_id, transcode_id, language, captions_url }
2. GET captions_url → whole captions.vtt in memory (small text file, no
   streaming needed)
3. Parse into ordered cues; assign sequence_index 0, 1, 2... by position
4. Query Qdrant: which sequence_index values already exist for this
   media_file_id? (idempotency: skip cues a previous, partially-failed
   attempt already wrote)
5. Embed the cues NOT already present, up to `EMBED_CONCURRENCY` (8, matching
   the Rails-side `Video::Transcriber`'s bound for the same reason: enough to
   amortize network latency across many small calls, without sending so many
   requests at once that Google's API starts rate-limiting) at a time — order
   doesn't matter, since sequence_index was already fixed in step 3
6. Upsert each as a point with its deterministic ID
7. All cues for this media_file_id now present in Qdrant → ack
```

If step 5 or 6 fails partway (say, cue 40 of 200), the message is nacked (no
requeue) rather than acked, entering the retry topology from §1. On redelivery,
step 4's check means only the genuinely-missing cues are retried — not the
whole video.

### 6. Deletion flow (`transcript.deleted` handler)

Much simpler — no per-item state to track, since delete-by-filter is a single
call regardless of how many cues a video had, and repeating it is harmless.

```
1. Receive { media_file_id }
2. Delete every point in transcript_cues where payload.media_file_id matches
3. Ack
```

### 7. Rails-side addition

`MediaFile#start_transcode!` already marks the previous transcode
`superseded` the moment a video is replaced — that is the exact point at
which the old transcript becomes invalid. It now also publishes
`transcript.deleted { media_file_id }`, via the same `Video::TranscriptEvents`
and retry-on-publish-failure job pattern already built for
`NotifyTranscriptReadyJob`. Unlike that job, this one needs no "wait until
ready" guard (the moment of superseding is known synchronously) and no
idempotency-tracking column (deleting an already-deleted `media_file_id` is a
no-op) — it fires plainly at that point.

Deletion is **not** deferred until the new transcode's transcript is ready:
it happens immediately at supersede time. This means there is a window with
zero searchable content for that video while it reprocesses — accepted,
since the video itself is simultaneously showing "Processing…" and isn't
watchable either, so having no search results for it during that same window
is consistent rather than a gap.

### 8. Embeddings-service components

| File/module | Responsibility |
|---|---|
| `main.py` | FastAPI app; `/health`; starts the consumer(s) on the lifespan startup event |
| `consumer.py` | Connects to RabbitMQ (`aio-pika`), runs both queue consumers, handles ack/nack and the dead-letter bookkeeping |
| `vtt.py` | Parses a WebVTT file into ordered cues (text, start, end) |
| `embeddings.py` | Wraps the Google embedding API call (one cue's text in, one vector out); `ingest.py` bounds concurrency across calls to it at `EMBED_CONCURRENCY` |
| `qdrant_client.py` | Wraps collection setup, the "which sequence_index values exist" query, upsert, and filter-delete |
| `ingest.py` | The `transcript.ready` handler — orchestrates §5 |
| `delete.py` | The `transcript.deleted` handler — orchestrates §6 |

### 9. Testing

Following the same principle used throughout the Rails side of this project:
real infrastructure where practical, a fake only for the one call that costs
money and isn't deterministic.

- **Qdrant and RabbitMQ:** tested against the real, local `docker-compose`
  services — no mocks. This proves the idempotent-upsert, the
  sequence_index-based skip-what-exists check, and the dead-letter/retry
  topology actually work, not just that code compiles.
- **Google's embedding API:** injected as a fake client (matching how
  `Video::Transcriber` on the Rails side takes a `client:` parameter) — tests
  never call the real API or spend money, and results are deterministic.
- A stress/concurrency test proves that redelivering the same
  `transcript.ready` message twice (simulating a duplicate delivery) never
  creates duplicate points in Qdrant.

### 10. Local development

`docker-compose.yml` gains two more services: `qdrant` (the vector database)
and `embeddings-service` itself, so `docker compose up` still brings up the
whole system in one command, consistent with how Postgres/Redis/RustFS/
RabbitMQ are already wired in.

## Out of scope (deliberately, for now)

- **A search/query endpoint.** Nothing yet needs to call one; building it now
  would be speculative. Planned as the immediate next phase, reusing the same
  `sequence_index`-based context-expansion this design already sets up for.
- **Grouped/windowed chunking**, in favor of per-cue embeddings with
  query-time expansion (§3).
- **A leader-election or locking mechanism** for the consumer. A single
  instance is assumed for now; RabbitMQ's own "competing consumers" pattern
  means running more than one instance later needs no design change here —
  each message still only goes to one consumer.

## Risks / open items

- The exact embedding output dimensionality must be pinned against Google's
  current API before the Qdrant collection is created, since the collection's
  vector size can't be changed without recreating it.
- `captions_url`'s presigned-link expiry (6h, set on the Rails side) is far
  longer than this service's expected processing time (seconds, even with
  retries), so no change is needed there for now — flagged only in case
  future retry backoff windows grow large enough to approach it.
