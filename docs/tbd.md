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
