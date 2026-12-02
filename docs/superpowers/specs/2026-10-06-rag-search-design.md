# RAG Search Design

## Goal

Add a single search endpoint to `embeddings-service` that answers a free-text
question about one video using the transcript cues already ingested into
Qdrant: embed the question, find the closest matching cues within the video
named by the request's `media_file_id`,
expand each with its immediate neighbors for context, and have Gemini
generate a grounded answer. No UI yet — this phase is the API only. A
widget to be built later will call it.

## Scope

- **In scope:** one HTTP endpoint (`POST /search`) in `embeddings-service`,
  scoped to a single video (the caller passes that video's `media_file_id`),
  using the existing Qdrant collection and the existing Google API key.
- **Out of scope:** cross-library search (searching every video at once),
  any Rails-side UI or controller, access control / per-user
  visibility (none exists on `MediaFile` today — search stays open),
  multi-turn conversation history, response caching, a relevance-score
  cutoff that suppresses low-quality matches (the model is simply told to
  say so if the context doesn't answer the question).

## Architecture

```
POST /search {"media_file_id": 3, "query": "..."}
  -> Embedder.embed(query)                         (existing, app/embeddings.py)
  -> CueStore.search(media_file_id, vector, limit=TOP_K)  (new)
  -> for each hit: CueStore.neighbors(media_file_id, sequence_index)  (new)
  -> Generator.answer(query, context_cues)          (new, app/generation.py)
  -> {"answer": "...", "sources": [...]}
```

Two new pieces, one new method on an existing class:

- **`CueStore.search`** and **`CueStore.neighbors`** (added to
  `app/qdrant_store.py`) — the only two places that talk to Qdrant for
  reading. `search` is a nearest-neighbor query filtered to one
  `media_file_id`, reusing the existing `CueStore._media_file_filter` so
  hits can only come from the requested video. `neighbors` fetches the cues at `sequence_index - 1` and
  `sequence_index + 1` for a given `media_file_id`, reusing the same
  "small-to-big" pattern already used by ingestion's documented RAG
  strategy: cues are embedded individually, context is expanded at query
  time rather than stored redundantly.
- **`Generator`** (new file, `app/generation.py`) — calls Google's
  `generateContent` endpoint with the retrieved context and the question,
  and returns the answer text. Mirrors `Embedder`'s shape exactly: a
  `client` constructor parameter that tests replace with a fake, a real
  HTTP call behind it otherwise. Separate from `Embedder` because it's a
  different model and a different endpoint (`generateContent`, not
  `embedContent`) — conflating them into one class would mean every
  caller has to know which method maps to which model.
- **`search` handler** (new file, `app/search.py`) — the orchestration
  described above: embed, retrieve, expand, generate, shape the response.
  Takes `store`, `embedder`, `generator` as parameters (same
  dependency-injection shape as `handle_transcript_ready`), so it is
  testable without any of the three being real.
- **Route** — one new `@app.post("/search")` in `app/main.py`, constructing
  the same `store`/`embedder` the lifespan already builds, plus a new
  `Generator`.

## Data flow and response shape

Request:
```json
{"media_file_id": 3, "query": "what did they say about the budget"}
```

Both fields are required; a request missing either is rejected with HTTP
422 by FastAPI's request validation before any embedding call is made.
`media_file_id` is the Rails `MediaFile` id — the same value ingestion
already stores on every cue's payload.

Response:
```json
{
  "answer": "They said the budget was approved for Q2.",
  "sources": [
    {"media_file_id": 3, "transcode_id": 7, "sequence_index": 12,
     "text": "the budget was approved for Q2", "start": 45.2, "end": 48.1,
     "score": 0.83}
  ]
}
```

`sources` lists only the original top-K hits (not their neighbors — the
neighbors exist purely to give Gemini more surrounding text; the widget
doesn't need them to jump to a moment, since the top-K hit's own timestamp
already locates it). Each source carries `score` (Qdrant's cosine
similarity) so a future UI can decide its own display threshold without
this endpoint making that call.

**No match:** if `search` returns zero hits — the video has no ingested
cues, or the `media_file_id` is unknown to Qdrant — skip the Gemini call
entirely and return
`{"answer": "I couldn't find anything relevant.", "sources": []}`. A
video that genuinely has nothing isn't a reason to spend an API call. An
unknown id is deliberately not a 404: this service has no way to tell "no
such video" from "video with no transcript yet" without asking Rails.

**Generation failure:** if the Gemini call raises, the endpoint returns
HTTP 502 with the error message. This is a synchronous request/response
endpoint, not a queued event — there is no retry topology here, unlike
ingestion.

## Retrieval details

- `TOP_K = 5` (a module constant in `app/search.py`, matching the style of
  `EMBED_CONCURRENCY` in `app/ingest.py`).
- `CueStore.search` always filters on `media_file_id` — there is no
  unfiltered mode. This needs no new ingestion-side work: every cue was
  already stored with its `media_file_id` as plain payload, and
  `_media_file_filter` already builds exactly this filter for
  `existing_indices` and `delete_media_file`. All `TOP_K` hits therefore
  come from the one requested video.
- Neighbor expansion fetches at most 2 extra cues per hit
  (`sequence_index - 1` and `+ 1`); a hit at the start or end of its video
  simply gets fewer. Expanded text is concatenated in sequence order
  (neighbor-before + hit + neighbor-after) before being handed to Gemini,
  so the model reads it as continuous text, not three disconnected
  fragments.
- The exact Qdrant client method for vector search (`search` vs
  `query_points`, depending on the pinned `qdrant-client` version) and
  whether `MatchAny` is the right filter class for "sequence_index is
  either X or Y" are implementation-time checks against the real installed
  library — this codebase has already hit two cases this branch
  (`MatchRange` didn't exist, `Range` did; `text-embedding-004` was
  retired) where an assumed API shape turned out wrong. The plan must
  verify both against the real library before relying on them.

## Generation details

- Model: **not hardcoded in this spec.** `text-embedding-004` was already
  found retired once this branch; the same risk applies to whatever
  `generateContent`-capable model name gets written down today. The
  implementation plan must call `ListModels` against the real API (the
  same way the real embedding model and vector size were confirmed) and
  use whatever model it finds that supports `generateContent`, preferring a
  fast/cheap tier (a "flash"-class model if one is listed) since this is a
  synchronous user-facing call, not a batch job — and preferring a stable
  release over a "-preview" suffixed one when both are available, the same
  tie-break already made for the embedding model (`gemini-embedding-001`
  over `gemini-embedding-2-preview`).
- Prompt shape: a short system-style instruction ("answer only using the
  provided context; say so plainly if the context doesn't answer the
  question") followed by the expanded context blocks, followed by the
  question. The model is not asked to produce citations itself — citations
  come from `sources`, which is assembled from Qdrant's own metadata, not
  from anything the model says. Asking the model to self-report which
  cue it used is a second, less reliable source of truth for the same
  information this code already has exactly.

## Testing

- `CueStore.search` / `.neighbors`: same in-memory Qdrant (`location:
  ":memory:"`) already used by every other `qdrant_store` test — upsert
  known cues for two different videos, assert search returns the closest
  ones from the requested video only (a closer-matching cue in the other
  video must not appear), assert neighbors
  returns the right sequence indices and nothing when there are none.
- `Generator`: unit-tested with a fake client exactly like `Embedder`'s
  existing test, asserting the prompt is built correctly and the response
  is parsed correctly — no real network call in the automated suite.
- `search` handler: fake store + fake embedder + fake generator, covering:
  a normal hit with sources populated, the no-match path for a video with
  no cues
  (Gemini never called — assert on the fake generator's call count, not
  just the response body), and a generation failure propagating as the
  documented error.
- One real-API manual verification step (not part of the automated suite,
  matching how `test_embeddings.py`'s real call was handled): call the
  real endpoint once against the real, now-fixed `GOOGLE_API_KEY` and read
  back an actual generated answer, the same way Task 3's real embedding
  call was manually verified for this branch.

## Risks

- Same Google API key is now used for three different calls (Speech-to-Text,
  `embedContent`, `generateContent`) — if Google's per-model API
  restrictions on this key change again, any of the three could silently
  start failing independently. Nothing in this design detects that beyond
  the existing symptom (HTTP errors surfacing as 502s here, or retries/
  dead-lettering on the ingestion side).
- No relevance threshold means a query with no good matches still gets
  Gemini's best attempt at an answer from weak context, rather than a
  clean "no match" response. Accepted for this phase per scope — a future
  phase can add a score cutoff once there's real usage data to pick one
  from.
