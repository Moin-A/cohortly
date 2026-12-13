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

  # Cohort image (Create Cohort's "Cohort Image"): the kinds and size accepted.
  COHORT_IMAGE_TYPES = %w[image/jpeg image/png image/webp].freeze
  COHORT_IMAGE_MAX_BYTES = 5.megabytes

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

  freeze
end
