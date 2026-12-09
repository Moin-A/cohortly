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

One row per class. The teacher creates it when going live. It also holds the teacher's
Cloudflare connection, since a class has exactly one teacher; there is no separate teacher
table.

| Column | Notes |
|---|---|
| `cohort_id` | The teacher is reached through the cohort. |
| `status` | `starting`, `live`, `ended` (a plain enum). |
| `cloudflare_session_id` | The teacher's session, returned by Cloudflare `POST /sessions/new`. Replaced on teacher reconnect. |
| `track_names` | The teacher's tracks, e.g. `["video", "audio"]`, sent when publishing. |
| `started_at` | Set when Cloudflare confirms the teacher's tracks are published. |
| `ended_at` | Set when the teacher ends the stream. |

- Partial unique index on `cohort_id` where `status` is `starting` or `live`: one active stream
  per cohort.
- `belongs_to :cohort`, `has_many :participants`
- Created with `status: starting` before any Cloudflare call; `cloudflare_session_id` is saved
  after `sessions/new`; `track_names`, `status: live` and `started_at` after `tracks/new`, then
  `stream_started` is broadcast. If a Cloudflare call fails, the row is marked `ended`.

### `live_session_participants`

Students only, one row per student per class. Created when that student clicks watch, never
in advance by the teacher.

| Column | Notes |
|---|---|
| `live_session_id` | |
| `user_id` | The student. |
| `cloudflare_session_id` | The student's session, returned by `POST /sessions/new`. Replaced on reconnect. |
| `status` | `connecting`, `connected`, `left` (the connection's state, not the class's). |
| `joined_at`, `left_at` | Gives attendance. |

- Unique index on (`live_session_id`, `user_id`): a reconnect reuses the row.
- `belongs_to :live_session`, `belongs_to :user`
- Created (or reused) with `status: connecting` on `POST /watch`; `cloudflare_session_id` is
  saved after `sessions/new`; `connected` and `joined_at` are set after `PUT /watch`
  (renegotiate) succeeds.
- The browser never sends a Cloudflare session ID. Rails finds the row by `current_user` and
  `live_session`.
- SDP offers and answers are not stored: each is single-use.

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
`LiveSession`. They can be hard-coded as `video` and `audio`. Dynamic names would only be needed for extra tracks, such as a screen
share.

### Late join and reconnect

A student who arrives after `stream_started`, or whose connection drops, does not rely on the
broadcast. They call `GET /live_sessions/:id`, then `POST /live_sessions/:id/watch`, which reads
the current `cloudflare_session_id` and `track_names` from the `LiveSession`.

### Teacher reconnect

A teacher who reconnects gets a new Cloudflare session. Rails updates `cloudflare_session_id` on
the `LiveSession` and broadcasts `tracks_changed`, and students pull again.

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
5. **The Rails flow.** The `Cloudflare::Sfu` client, `LiveSession`, `LiveSessionParticipant`, the membership checks, `CohortChannel` and the broadcasts, tested against the fixtures.
