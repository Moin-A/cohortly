# frozen_string_literal: true

# Connecting people to a live class through Cloudflare Realtime. One shared
# flow (Adapters::Base) with an adapter per role:
#
#   Adapters::Teacher   creates the live session and pushes the teacher's tracks
#   Adapters::Student   pulls the teacher's tracks into a student's session
#
# Both write live_session_participants, the one record of who is connected.
# The browser only ever gets SDP back; Cloudflare session ids stay in Rails.
module LiveSessions
  class Error < StandardError; end

  # The user may not do this: not the cohort's teacher, or not enrolled.
  class NotAllowed < Error; end

  # The cohort already has a starting or live session.
  class AlreadyLive < Error; end

  # There is nothing to watch yet: the session isn't live, or the teacher
  # isn't connected.
  class NotLive < Error; end

  # What an adapter hands back: the participant's row, and the SDP for their
  # browser (the answer for a teacher, the offer for a student; nil once a
  # student's answer has been passed on).
  Connection = Data.define(:participant, :sdp)
end
