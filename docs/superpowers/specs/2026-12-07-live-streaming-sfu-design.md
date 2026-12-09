# Live Streaming (Cloudflare Realtime SFU) Design

## Functional requirements

- A teacher can go live for one of their cohorts.
- Students with an active enrollment in that cohort can watch the live stream.
- When the teacher goes live, students on the cohort page are notified (`stream_started`).
- A student who joins late, or reconnects, can start watching the stream already in progress.
- If the teacher's connection drops and reconnects, students are notified and keep watching.
- The teacher can end the stream; students are notified (`stream_ended`).
- Anyone without an active enrollment can neither be notified about nor watch the stream.
- When an enrollment is refunded or cancelled, that student's viewing is cut off.

## Non-functional requirements

- **Scale:** about 30 viewers per cohort. The teacher uploads one stream; the SFU fans it out.
  A browser-to-browser mesh is ruled out, since 30 uploads of about 2.5 Mbps each
  (about 75 Mbps) is beyond a home connection.
- **Cost:** Cloudflare Realtime bills $0.05 per GB sent to viewers, after 1,000 GB free a month
  (shared with TURN). A 2-hour, 30-student class at 720p (about 1.5 Mbps) is about 40 GB, so
  about 25 classes a month fall inside the free tier and about $2 each beyond it.
- **Security:** the Cloudflare app secret lives only in Rails (credentials or a k8s secret),
  never in the browser.
- **Network:** Cloudflare's proxy does not carry WebRTC media, but it does carry WebSockets.
  Signaling uses Action Cable through the proxy; media goes browser ↔ Cloudflare Realtime
  directly.

## API

### Rails HTTP endpoints

| Endpoint | Who | What it does |
|---|---|---|
| `POST /cohorts/:cohort_id/live_sessions` | Teacher | Creates a `LiveSession` and its Cloudflare session. |
| `POST /live_sessions/:id/publish` | Teacher | Body: SDP offer and tracks (`[{mid, trackName}]`). Pushes the tracks to Cloudflare, saves the track names, broadcasts `stream_started`. Returns the SDP answer. |
| `GET /live_sessions/:id` | Enrolled student | Current status, for late joins and reconnects. |
| `POST /live_sessions/:id/watch` | Enrolled student | Creates the student's Cloudflare session and pulls the teacher's tracks into it. Returns Cloudflare's SDP offer. |
| `PUT /live_sessions/:id/watch` | Enrolled student | Body: the browser's SDP answer. Sends it to Cloudflare (renegotiate). |
| `POST /live_sessions/:id/end` | Teacher | Ends the session, closes the Cloudflare sessions, broadcasts `stream_ended`. |

Every student endpoint checks `cohort.member?(user)` (backed by enrollments once they exist).

### Action Cable

`CohortChannel` (param: `cohort_id`). `subscribed` rejects anyone without an active enrollment
or who is not the cohort's teacher.

| Event | When |
|---|---|
| `stream_started` | The teacher has published tracks. |
| `tracks_changed` | The teacher reconnected with a new session. |
| `stream_ended` | The teacher ended the stream. |

### Cloudflare Realtime calls (from Rails only)

| Call | Used for |
|---|---|
| `POST /sessions/new` | A new session, for the teacher or a student. Returns `sessionId`. |
| `POST /sessions/{id}/tracks/new` | `location: "local"`: the teacher pushes tracks. `location: "remote"` with the teacher's `sessionId` and track names: a student pulls them. |
| `PUT /sessions/{id}/renegotiate` | Sends the student browser's SDP answer. |
| `PUT /sessions/{id}/tracks/close` | Cuts off a viewer, or ends the stream. |

The exact request and response shapes are confirmed with a throwaway test page before the Rails
flow is built.

## Core entities

Membership tables (enrollments, invite links, payments) come later. Until then, every access
check goes through one method, `cohort.member?(user)`, which tests stub and which enrollments
will back later.

### `cohorts`

| Column | Notes |
|---|---|
| `account_id` | The teacher's account. |
| `title` | |
| `starts_at`, `ends_at` | |

`has_many :live_sessions`

### `live_sessions`

One row per class. Describes the class only; every Cloudflare connection, the teacher's
included, lives in `live_session_participants`.

| Column | Notes |
|---|---|
| `cohort_id` | |
| `status` | `starting`, `live`, `ended` (a plain enum). |
| `started_at` | Set when Cloudflare confirms the teacher's tracks are published. |
| `ended_at` | Set when the teacher ends the stream. |

- Partial unique index on `cohort_id` where `status` is `starting` or `live`: one active stream
  per cohort.
- `belongs_to :cohort`, `has_many :participants`

### `live_session_participants`

One row per person per class, teacher and students alike: the single source of truth for
Cloudflare connections.

| Column | Notes |
|---|---|
| `live_session_id` | |
| `user_id` | |
| `type` | STI: `LiveSessionParticipant::Teacher` or `LiveSessionParticipant::Student`. |
| `cloudflare_session_id` | Returned by Cloudflare `POST /sessions/new`. Replaced on reconnect. |
| `track_names` | The tracks this participant publishes, e.g. `["video", "audio"]` for the teacher; empty for watching students. |
| `status` | `connecting`, `connected`, `left` (the connection's state, not the class's). |
| `joined_at`, `left_at` | Gives attendance. |

- Unique index on (`live_session_id`, `user_id`): a reconnect reuses the row.
- Partial unique index on `live_session_id` where `type` is the teacher class: one teacher per class.
- `belongs_to :live_session`, `belongs_to :user`
- Rows are created when each person connects (the teacher on publish, a student on watch),
  never in advance.
- The browser never sends a Cloudflare session ID. Rails finds the row by `current_user` and
  `live_session`.
- SDP offers and answers are not stored: each is single-use.

### Code structure

- **`Cloudflare::Sfu`**: one client for the Cloudflare API (`sessions/new`, `tracks/new`,
  `renegotiate`, `tracks/close`). Knows nothing about teachers or students. Specs replay the
  dry-run fixtures for the whole API flow.
- **Two adapters** on top of it, both writing `live_session_participants`:
  - **Teacher (publisher):** creates the session, pushes tracks (`location: "local"`), saves
    `track_names`, and sets the live session `live` and broadcasts `stream_started`.
  - **Student (viewer):** checks `cohort.member?(user)`, creates the session, pulls the
    teacher's tracks (`location: "remote"`) and renegotiates.
- Each adapter is specced on its own against a fake `Cloudflare::Sfu`.
- The participant's kind is STI (`LiveSessionParticipant::Teacher` / `::Student`), so there is
  no separate `role` column to maintain.

## Deep dive

### Access control

Track IDs are not treated as secret. Pulling a track requires the Cloudflare app secret, which
only Rails holds, so a leaked track ID is useless on its own.

1. `CohortChannel` rejects non-members, so they never receive the events.
2. `POST /live_sessions/:id/watch` checks `cohort.member?(user)` before Rails makes the pull call.
3. The browser never sends a Cloudflare session ID; Rails looks up the requester's own
   participant row, so nobody can act on someone else's session.
4. When a member loses access, Rails reads their `cloudflare_session_id` and closes it on
   Cloudflare (`tracks/close`, `force: true`), then marks the row `left`.

### Track names

The teacher's browser sends its track names when publishing, and Rails stores them on the
teacher's participant row. They can be hard-coded as `video` and `audio`. Dynamic names would only be needed for extra tracks, such as a screen
share.

### Late join and reconnect

A student who arrives after `stream_started`, or whose connection drops, does not rely on the
broadcast. They call `GET /live_sessions/:id`, then `POST /live_sessions/:id/watch`, which reads
the teacher participant's current `cloudflare_session_id` and `track_names`.

### Teacher reconnect

A teacher who reconnects gets a new Cloudflare session. Rails updates `cloudflare_session_id` on
the teacher's participant row and broadcasts `tracks_changed`, and students pull again.

### Next phase: presence and auto-end

Not in v1.

- **Signals:** Action Cable `unsubscribed` (socket closed), the browser's
  `RTCPeerConnection` state (`disconnected` / `failed`, reported over the channel), and a
  heartbeat every 15 to 30 seconds that updates a new `last_seen_at` column on
  `live_session_participants`.
- **One event:** each signal only instruments `live_session.participant_left` with
  `ActiveSupport::Notifications` (payload: participant, reason). One subscriber,
  `LiveSessions::Presence`, marks the row `left` and, if no participant is still `connected`,
  schedules `EndIdleLiveSessionJob` after a grace period of about 5 minutes.
- **Auto-end:** the job rechecks, then sets the live session `ended`, closes leftover
  Cloudflare sessions and broadcasts `stream_ended`. A periodic sweep (like
  `SweepStuckTranscodesJob`) ends `live` sessions with no connected participant, and marks
  participants with a stale `last_seen_at` as `left`.
- **Teacher reconnect:** find the active live session's teacher participant row, call
  `sessions/new`, overwrite `cloudflare_session_id`, push tracks again, broadcast
  `tracks_changed`.

### Next phase: Cloudflare call edge cases

Not in v1.

**In `Cloudflare::Sfu` (once, for every call):**
- Short timeouts (5 to 10 seconds); these calls block a web request.
- Retry 5xx and 429 once or twice with backoff; no retry on other 4xx.
- 401 raises a distinct error and alerts: the secret is wrong or expired.
- `tracks/new` can return 200 with per-track errors: check every track, not just the status.
- Log session ID, status and duration; never the secret or full SDPs.

**In the adapters:**
- `sessions/new` succeeds but `tracks/new` fails: mark the participant `left` (and the live
  session `ended` for the teacher), close the session.
- `requiresImmediateRenegotiation` on a pull: the browser must answer before media flows.
- A student pulls before the live session is `live`: reject with "not live yet".
- The teacher reconnected during a pull: look up the new session, retry once.
- Duplicate clicks: unique indexes, plus `with_lock` on the participant row.
- Never call Cloudflare inside a database transaction: write the row, call, then update.
  A Cloudflare session the database doesn't know about is harmless; Cloudflare times it out.

### Build order

1. **Cloudflare app.** Create a Realtime SFU app in the dashboard. The App ID goes in config;
   the secret goes in Rails credentials or a k8s secret, never in chat or the repo.
2. **Dry run.** A throwaway script: headless Chromium with a fake camera publishes, a second
   page pulls, and a small script makes the Cloudflare calls. It records every request and
   response for `sessions/new`, `tracks/new` (push), `tracks/new` (pull), `renegotiate` and
   `tracks/close`.
3. **Fixtures.** Strip the secret and IP addresses from the recordings and save them under
   `spec/fixtures/cloudflare_sfu/`. The `Cloudflare::Sfu` client's tests replay them, so they
   check against Cloudflare's real shapes rather than assumed ones.
4. **Confirm media.** The container running the dry run may block UDP, so video may not flow
   there even though every API call succeeds. Run the same page once on a laptop to see video
   actually play.
5. **The Rails flow.** The `Cloudflare::Sfu` client, the two adapters, `LiveSession`, `LiveSessionParticipant`, the membership checks, `CohortChannel` and the broadcasts, tested against the fixtures.
