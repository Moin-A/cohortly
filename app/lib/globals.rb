# frozen_string_literal: true

# App-wide names and values that no single class owns. Frozen: nothing can be
# added to or redefined in this module at runtime.
module Globals
  # The HttpOnly cookie holding the refresh token (Api::BaseController). The
  # browser only sends it to REFRESH_COOKIE_PATH, and deleting it needs the
  # same path, so both live here.
  REFRESH_COOKIE = :refresh_token
  REFRESH_COOKIE_PATH = "/api/session"

  # Access token (AccessToken): a short-lived JWT sent as "Authorization: Bearer".
  ACCESS_TOKEN_TTL = 15.minutes
  ACCESS_TOKEN_ALGORITHM = "HS256"

  # Refresh token (RefreshToken). A reused token within the grace period is
  # allowed (two tabs refreshing at once); later it means theft.
  REFRESH_TOKEN_LIFETIME = 30.days
  REFRESH_TOKEN_REUSE_GRACE = 30.seconds
  REFRESH_TOKEN_BYTES = 32 # random bytes in each token

  # Users
  USER_NAME_MAX_LENGTH = 100
  # Sign-up's "Joining as" choice (params[:role]) → the User subclass (STI)
  # to create. Anything else, or nothing, makes a Student.
  USER_SIGN_UP_TYPES = { "teach" => "Teacher", "learn" => "Student" }.freeze
  USER_DEFAULT_TYPE = "Student"

  # Cohorts and their content (Cohort → Chapter → Activity).
  COHORT_TITLE_MAX_LENGTH = 120
  COHORT_DESCRIPTION_MAX_LENGTH = 500 # the counter in Create Cohort's Description
  CHAPTER_TITLE_MAX_LENGTH = 120
  ACTIVITY_TITLE_MAX_LENGTH = 160

  # An assignment's document (Assignment#instructions): its longest HTML, and
  # what the rich text editor can make. Anything else is dropped on save.
  ASSIGNMENT_DOCUMENT_MAX_LENGTH = 100_000
  ASSIGNMENT_DOCUMENT_TAGS = %w[p br h2 h3 strong em u s code a ul ol li blockquote pre hr].freeze
  ASSIGNMENT_DOCUMENT_ATTRIBUTES = %w[href start].freeze

  # Cohort image (Create Cohort's "Cohort Image"): the kinds and size accepted.
  COHORT_IMAGE_TYPES = %w[image/jpeg image/png image/webp].freeze
  COHORT_IMAGE_MAX_BYTES = 5.megabytes

  # draft until the teacher submits it (Cohort#submit).
  COHORT_STATUSES = %w[draft published].freeze

  # Dates on a cohort's landing page are shown in this time zone.
  COHORT_TIME_ZONE = "Asia/Kolkata"

  # Joining a cohort (JoinsController): codes tried per email.
  JOIN_ATTEMPTS = 10
  JOIN_ATTEMPTS_WINDOW = 3.minutes
  OTP_LENGTH = 6
  # How long a new student has, after their code, to choose a password.
  JOIN_PROOF_TTL = 30.minutes
  # How long the code that signs a student in to the React app lasts.
  SIGN_IN_TOKEN_TTL = 10.minutes

  # The most a cohort can cost a student: ₹10,00,000, in paise.
  COHORT_PRICE_MAX_PAISE = 10_00_000_00

  # Subscription plans (Plan). PLAN_DEFAULTS are the launch plans, the same rows
  # the migrations leave; a nil limit means no cap. Changing them
  # here doesn't change plans already in a database.
  PLAN_INTERVALS = %w[none month year].freeze
  # The limit columns, copied from the plan onto each new subscription.
  PLAN_LIMITS = %i[seat_count max_cohorts max_activities_per_chapter max_chapters_per_cohort].freeze
  # What the plan includes (yes or no), copied the same way.
  PLAN_FEATURES = %i[paid_cohorts].freeze
  PLAN_DEFAULTS = [
    { key: "free", name: "Free", interval: "none", price_paise: 0,
      seat_count: 20, max_cohorts: 1, max_activities_per_chapter: 3, max_chapters_per_cohort: 3, paid_cohorts: false },
    { key: "monthly", name: "Monthly", interval: "month", price_paise: 2_000_00,
      seat_count: 40, max_cohorts: nil, max_activities_per_chapter: nil, max_chapters_per_cohort: nil, paid_cohorts: true },
    { key: "yearly", name: "Yearly", interval: "year", price_paise: 22_000_00,
      seat_count: 50, max_cohorts: nil, max_activities_per_chapter: nil, max_chapters_per_cohort: nil, paid_cohorts: true }
  ].freeze

  # Action Cable (/cable). A browser can't send "Authorization" on a
  # WebSocket, but it can send subprotocols, so the React app offers
  # "Sec-WebSocket-Protocol: actioncable-v1-json, bearer, <access token>"
  # (ApplicationCable::Connection). Unlike a URL, the header isn't logged.
  CABLE_BEARER_PROTOCOL = "bearer"

  # GraphQL (CohortlySchema): the largest query one request may send.
  GRAPHQL_MAX_DEPTH = 10
  GRAPHQL_MAX_COMPLEXITY = 200

  # Cloudflare Realtime (Cloudflare::Realtime), for live streaming. The app id
  # goes after the base URL. Timeouts are in seconds.
  CLOUDFLARE_REALTIME_BASE_URL = "https://rtc.live.cloudflare.com/v1/apps/"
  CLOUDFLARE_REALTIME_OPEN_TIMEOUT = 5
  CLOUDFLARE_REALTIME_READ_TIMEOUT = 15
  # What a teacher's browser may publish in a live class.
  LIVE_TRACK_NAMES = %w[audio video].freeze

  # Recording a class (BrowserRecording). S3 numbers parts 1..10,000.
  RECORDING_MAX_PARTS = 10_000
  RECORDING_PART_URL_TTL = 15.minutes
  # Watching one (Video::Playlists.for_browser). The browser loads the list of
  # pieces once, so their links must outlast the class.
  RECORDING_PIECE_URL_TTL = 3.hours
  # How long after its last part a recording counts as abandoned.
  RECORDING_ABANDONED_AFTER = 1.hour
  # After a reload, time for the old page's last part to arrive.
  RECORDING_LAST_PART_GRACE = 1.minute

  # Searching a class recording (TranscriptSearch, Embeddings::Client). The
  # longest question; timeouts in seconds, read long enough for an answer.
  TRANSCRIPT_SEARCH_QUERY_MAX_LENGTH = 500
  EMBEDDINGS_OPEN_TIMEOUT = 2
  EMBEDDINGS_READ_TIMEOUT = 30
  # Tries at sending a published assignment to the embeddings service.
  ASSIGNMENT_NOTIFY_ATTEMPTS = 5

  freeze
end
