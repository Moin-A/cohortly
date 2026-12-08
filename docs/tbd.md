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
