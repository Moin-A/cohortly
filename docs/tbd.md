# TBD

Known work that's been discussed and deliberately put off.

## Refresh tokens: one row per session

**Problem.** `refresh_tokens` grows without limit. Every refresh inserts a new
row and only marks the old one revoked; nothing deletes rows. One open tab
refreshes about every 15 minutes, so that's roughly 96 rows a day, about 2,900
per user per device over the 30-day token lifetime, or millions of rows at a
few thousand users.

**Plan (chosen over a cleanup-only job).** Keep one row per sign-in (one per
signed-in device) and rotate it in place:

- **Sign-in** creates the row.
- **Refresh** updates it: the new digest replaces `token_digest`; the old one
  moves to a new `previous_digest` column, with `rotated_at`.
- **Reuse of the previous token** within `REFRESH_TOKEN_REUSE_GRACE` is allowed
  (two tabs refreshing at once). After that it's treated as theft and the
  session is revoked.
- **Sign-out** deletes the row.
- **A daily Sidekiq job** deletes sessions that expired without a sign-out.

The table then holds one row per signed-in device.

**Trade-off.** Only the immediately previous token is remembered. An older
stolen token is just rejected as unknown, not treated as theft; still safe,
since it gets nothing.

**Changes.**
- Migration: add `previous_digest` (unique index) and `rotated_at` to
  `refresh_tokens`.
- `RefreshToken`: rewrite `rotate!` as an in-place update; `revoke` deletes.
- New sweep job, scheduled daily.
- Specs: update `spec/models/refresh_token_spec.rb`, add one for the sweep.
- No API or React changes: the cookie, endpoints and responses stay the same.

**Bonus.** With a row per device, a "signed-in devices" list with "sign out of
other devices" becomes straightforward.

## Transcript search: time limit and room beside indexing

**Problem.** A search can outlast the 30 seconds Rails waits for it
(`Globals::EMBEDDINGS_READ_TIMEOUT`). The embeddings service allows 30 seconds
to embed the question, and the `search-answers` branch adds up to 20 more for
Gemini to write the answer. Searches also share the embedder's 8 slots
(`Embedder.CONCURRENCY`) with indexing, which makes one call per caption cue, so
a question asked while a long recording is being indexed waits for a free slot.
The student then sees "Search isn't available right now" while the service may
still go on to call Gemini.

**Why it can wait.** It's a worst case: it takes a slow Google, or indexing and
a search at the same moment. We aren't running at production scale yet.

**Plan.**
- One limit of about 25 seconds on the whole search in the embeddings service,
  answering 502 when it runs out. Rails already handles that.
- Keep slots free for searches: a separate `Embedder` for them, or a cap on
  indexing (6 of the 8, say).

**Only if we reach Google's per-minute quota.** Pace indexing with a token
bucket. The slots limit how many calls run at once, not how many go out per
minute. A bucket alone wouldn't keep room for searches.

**When.** Before full-scale production, or sooner if searches start failing
while recordings are being indexed.

## Lesson search: a separate, structure-aware ingest pipeline

**Problem.** Only class transcripts are indexed for search. Written lessons
(`lessons.body`) aren't, so a question can't be answered from them.

**When.** Next, together with letting teachers write a lesson's text.

**Plan.** Index lessons through their own pipeline, next to the transcript one
(`embeddings-service/app/ingest.py`), because the two need cutting differently:

- **Lessons: structure-aware chunking.** Cut at the headings, so each chunk
  covers one idea, and keep the heading path on it ("Setters > Why use them").
  Split a section that's too long at its paragraphs. This is plain rules; it
  needs no LLM.
- **Transcripts: one chunk per caption cue, as now.** They have no headings.
  Cutting at sentence ends, pauses or topic changes is a separate improvement.

Both use the same `Embedder` and Qdrant, and the same step that writes answers.

**Needed first.** A standard format for lessons. `lessons.body` is plain text
with nothing that marks a heading; Markdown headings would be enough. A lesson
without headings falls back to its paragraphs.

**Changes.**
- Rails: every time a lesson is submitted, publish an event with its lesson id
  and text, as it does for a finished transcript. Deleting a lesson publishes
  one too.
- Embeddings service: a consumer and a Markdown chunker for lessons. Every
  submit reindexes the whole lesson: its old chunks are deleted and the new ones
  saved. Embed the new chunks before deleting the old, so a Google failure
  doesn't leave the lesson out of search, and ignore an event older than what's
  stored. (The transcript pipeline skips positions it has already stored, so
  that step can't be reused as it is.)
- Storage: each chunk has a source type and id, lesson or media file, since the
  two kinds of id can be the same number. Lesson chunks have a heading path
  instead of clip times.
- Search: Rails passes the lesson ids and media file ids to search, and the
  embeddings service only filters on them. Rails knows which lessons and
  recordings belong to a cohort and who may see them; the embeddings service
  doesn't need to know what a cohort is.

**Still to decide.** Whether students search one lesson or recording at a time,
or everything in their cohort. Passing ids works for both.

## Transcript search: contextual chunks, with prompt caching

**Problem.** Each caption cue is embedded on its own, and a cue is only a few
words (about 42 characters). "Never change it directly" doesn't say what "it"
is, so a question about React state can miss it.

**Goal.** Better matches from the transcript pipeline we already have, and
hands-on experience with how prompt caching works.

**Plan.** In `embeddings-service/app/ingest.py`, before embedding:

1. Group neighbouring cues into stretches of 30-60 seconds.
2. For each stretch, send Gemini the whole transcript plus that stretch, and get
   back a sentence or two saying what it's about.
3. Embed each cue with its stretch's note in front. Cues stay the chunks, so
   clip times stay exact.

One note per stretch, not per cue: an hour of class is roughly 1,000 cues, so
that many calls, but only about 60-120 stretches.

**Where prompt caching comes in.** Every call for a recording repeats the same
transcript. Gemini can keep its processed form and charge less for it on the
following calls. The number of calls stays the same, and nothing is cached on
our side.

- The prompt must start exactly the same each time: rules and transcript first,
  the stretch last.
- Start with implicit caching, which needs no extra parameters. A hit isn't
  guaranteed; explicit caching (create a cache, pass its name) is the next step.
- Make the first call alone, then the rest, so there's a cache to hit.
- Log `usageMetadata.cachedContentTokenCount` to see whether it works. A missing
  value means nothing was cached.
- Short transcripts won't be cached. Google lists a 4,096-token minimum for
  Gemini 3.5 Flash; check the one for `gemini-3.5-flash-lite`, which we use, and
  its prices before building.

**Changes to watch.**
- Store the note apart from the cue's `text`, which students see as a source.
- Recordings already indexed need reindexing, and ingest skips cues it has
  already stored, so their old ones must be deleted first.
- If Gemini fails, retry the message as for a failed embedding.

**How we'll know it helped.** Ask the same list of real questions before and
after, and compare which cues come back. Lessons can use the same step later.

## Transcript search: rerank the matches with Jev

**Problem.** Vector search compares the question and each cue as two separate
vectors. That's fast but rough: a cue on the same subject can rank above the one
that answers the question.

**Plan.** Between the vector search and Gemini:

1. Fetch about 50 candidates from Qdrant instead of 5 (`TOP_K`).
2. Have Jev, TypeSafe AI's decision model, score how well each one answers the
   question. Send the cue with its neighbours, as a cue alone is only a few words.
3. Keep the best 5, add their neighbours and go on as now.

If Jev fails or is slow, use Qdrant's order rather than fail the search.

**Why Jev.** Cheap, and close to the best in the comparisons found on 2026-12-22,
which are secondhand and used other data than ours:

- One (Kapa's, 1,000 cases) scored Voyage rerank-3 0.535 and Jev 1.14 0.532, with
  Jev ahead of the Cohere and Qwen models. Voyage also won on cost and speed
  there. Another found Jev cheaper than Voyage, so it depends on the setup.
- Listed at $0.042 per million input tokens (version 1.16 at $0.021 on
  OpenRouter), output free. Tests came to roughly $0.60-$5 per 1,000 searches,
  mostly with longer texts than ours. The cost follows the number of searches,
  not the length of recordings.

**Check before building.**
- Prices, version and API in TypeSafe's own docs. Jev is a general decision
  model that gives typed answers, not a ready-made rerank endpoint, so we write
  the relevance question ourselves.
- It's a new company and API key, and students' questions and class transcripts
  would be sent to it. Check its data terms.
- Time: tests saw about 0.5-1 second per search. It counts towards the time limit
  planned above.

**How we'll know it helped.** The same list of real questions as for contextual
chunks, tried one change at a time. Try Voyage on it too if Jev disappoints.
