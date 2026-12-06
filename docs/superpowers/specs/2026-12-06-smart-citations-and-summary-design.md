# Smart Citations and Smart Summary Design

## Goal

Two transcript features in `embeddings-service`, built in this order:

1. **Smart citations**: finish the existing search endpoint
   (`POST /media_files/{media_file_id}/search`, which today returns a
   placeholder answer) so it returns a real Gemini answer with inline,
   numbered citations, each one resolving to a timestamp the player can jump to.
2. **Smart summary**: once per video, when its transcript is ready, generate
   a short overview plus timestamped key points, store it, and serve it from
   `GET /media_files/{media_file_id}/summary`.

Both reuse the same `Generator` (Gemini `generateContent`), described in
`2026-10-06-rag-search-design.md`. Neither has a UI yet.

## Scope

- **In scope:** neighbor expansion and `Generator` (from the RAG search
  design), numbered citations on search, the summary consumer, its storage
  and its read endpoint, the extra queue Rails must declare.
- **Out of scope:** any Rails UI or controller, translated summaries,
  regenerating a summary on demand, cross-video search, access control,
  relevance cutoffs (all still deferred, as in the RAG search design).

## Decisions

| Question | Decision | Why |
|---|---|---|
| Build order | Citations first, then summary | Citations finish an endpoint that already exists; the summary is independent and can follow. |
| Summary language | The transcript's own language (`language` in the `transcript.ready` body) | No translation step; a student reads it in the language the teacher spoke. |
| Where the summary is stored | In `embeddings-service`, in a second Qdrant collection | Rails only publishes to RabbitMQ and has no consumer process. Sending the summary back to Rails would need a new long-running process or an authenticated callback endpoint. Keeping it here mirrors search: Rails will call one HTTP endpoint for each. |
| Who picks the citation | The model picks a block **number** from a fixed list; the timestamp always comes from Qdrant | Changes the RAG search design's "model is not asked to produce citations" rule, while keeping its concern: the model can never invent a timestamp, and a number outside the list is dropped. |

## 1. Smart citations

### Flow

```
POST /media_files/{id}/search {"query": "..."}
  -> Embedder.embed(query)
  -> CueStore.search(id, vector, limit=TOP_K)          (exists)
  -> for each hit: CueStore.neighbors(id, sequence_index)   (new)
  -> number the expanded hits [1]..[n] in score order
  -> Generator.answer(query, numbered_blocks)          (new)
  -> keep only valid [k] markers in the answer
  -> {"answer": "...", "sources": [{"n": 1, ...}, ...]}
```

### Prompt

The instruction says: answer only from the numbered excerpts; after each
claim, cite the excerpt number(s) it came from as `[k]`; if the excerpts do
not answer the question, say so plainly and cite nothing. Each block is sent
as `[k] (mm:ss) <neighbor-before> <hit> <neighbor-after>`.

### Validating citations

After generation, every `[k]` in the answer is checked against the block
numbers actually sent. A marker naming a number that was not sent is removed
from the text (and logged), never shown. Adjacent duplicates (`[2][2]`)
collapse to one.

### Response

The shape stays backward compatible: `sources` gains one field, `n`, the
number its block was given, so a UI turns `[k]` into a link to
`sources[k-1].start`. Sources the answer did not cite are still returned
(useful as "related moments").

```json
{
  "answer": "Verify the signature before processing [1], and make the handler idempotent [3].",
  "sources": [
    {"n": 1, "media_file_id": 3, "transcode_id": 7, "sequence_index": 12,
     "text": "...", "start": 760.2, "end": 764.9, "score": 0.83}
  ]
}
```

No-match and generation-failure behavior is unchanged from the RAG search
design (no Gemini call on zero hits; HTTP 502 if Gemini fails).

## 2. Smart summary

### Its own queue

The summary runs as a second consumer of `transcript.ready`, on a new
queue `transcript_summary`. It must not share the existing
`transcript_ready` queue: two consumers on one queue split the messages
between them instead of each receiving all of them. A separate queue also
means a failed summary never delays or blocks embedding.

**Retry routing must be isolated.** Today a failed message is dead-lettered
to `cohortly.retry` with its original routing key, and each `.retry` queue
is bound by that key. If `transcript_summary.retry` were bound by
`transcript.ready` too, every failed summary would also be redelivered to
the embedding consumer, and every failed embedding to the summary consumer.
So the new queue sets `x-dead-letter-routing-key: "transcript_summary"`,
and `transcript_summary.retry` binds to `cohortly.retry` by that key. The
two existing queues are left exactly as they are: changing their arguments
would make RabbitMQ refuse the redeclare (`PRECONDITION_FAILED`) from
whichever side still has the old arguments.

In code, `ROUTES` in `app/messaging/events.py` becomes a list that can carry
a per-queue retry key, and `declare_topology` uses it when present.

**Rails must declare the queue too.** `Video::TranscriptEvents.with_channel`
declares one durable queue per published routing key so no event is lost
before the consumer first starts. It gains the `transcript_summary` queue,
bound to `transcript.ready`, with arguments **identical** to the Python
side (`x-dead-letter-exchange: "cohortly.retry"`,
`x-dead-letter-routing-key: "transcript_summary"`); otherwise whichever side
declares second is refused.

### Generation

1. Fetch and parse the VTT exactly as ingestion does (`fetch_cues`).
2. If there are no cues, store nothing and ack.
3. Send the whole transcript in one call, one line per cue:
   `[mm:ss] text`. Even a two-hour session is a few tens of thousands of
   tokens, well inside a flash-class model's context, so there is no
   chunking or retrieval step.
4. Ask for JSON (`responseMimeType: application/json` with a response
   schema), in the transcript's language:
   `{"overview": "2-4 sentences", "key_points": [{"text": "...", "start": 760}]}`,
   3 to 8 key points.
5. Snap each `start` to the nearest real cue start, and drop key points
   whose `start` is outside the video. As with citations, timestamps come
   from the transcript, not from the model.

### Storage

A second Qdrant collection, `video_summaries`, one point per video, point
id derived from `media_file_id`. The summary lives in the payload:
`{media_file_id, transcode_id, language, overview, key_points, model, created_at}`.
Whether Qdrant accepts a collection with no vectors in the pinned
`qdrant-client` version, or needs a 1-dimension placeholder vector, is an
implementation-time check against the real library, the same rule the RAG
search design set for `query_points` and `MatchAny`.

Writing is an upsert, so a redelivered message just overwrites the same
point. The existing `transcript.deleted` handler also deletes the video's
summary point.

### Read endpoint

`GET /media_files/{media_file_id}/summary`

- `200` with the stored payload.
- `404` when there is none. Unlike search, this is a plain lookup: no
  summary means "not generated yet, or the video has no speech", and the
  caller shows nothing.

## Testing

Same style as the existing suite:

- `CueStore.neighbors`, and the summary store's upsert, read and delete:
  the in-memory Qdrant already used by `test_qdrant_store.py`.
- `Generator`: a fake client, asserting the prompt and parsing for both the
  answer and the JSON summary call.
- Citation validation: pure unit tests (an out-of-range marker is removed,
  duplicates collapse, an answer with no markers passes through).
- Search endpoint: fake store, embedder and generator; sources carry `n`;
  no Gemini call on zero hits; 502 on generation failure.
- Summary handler: fake fetch and generator; no cues stores nothing;
  timestamps are snapped; a generator error raises, so the retry topology
  handles it.
- Topology: `transcript_summary.retry` receives only the summary queue's
  dead letters, not the embedding queue's.
- Rails: `TranscriptEvents` declares `transcript_summary` with the same
  arguments as the Python side.
- One manual run against the real API key, as with the embedding model.

## Risks

- **Delete and ready can overlap on re-transcode.** They travel on different
  queues, so a delayed `transcript.deleted` could remove a summary already
  written for the new transcode. This is the same exposure the cue deletion
  already has. Accepted for now. A later fix is to include `transcode_id` in
  `transcript.deleted` and delete only older data.
- **One API key, four calls.** Speech-to-Text, `embedContent` and two uses
  of `generateContent` share `GOOGLE_API_KEY`, so a change to that key's
  restrictions could break any of them on its own.
- **Model names go stale.** The model is chosen with `ListModels` at
  implementation time, as the RAG search design requires, not written here.
