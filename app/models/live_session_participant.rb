# frozen_string_literal: true

# One person's connection to Cloudflare for one live session. STI: the type
# (Teacher or Student) says what they do, so there is no separate role column.
# Created when the person connects, never in advance; a reconnect reuses the
# row and replaces cloudflare_session_id.
class LiveSessionParticipant < ApplicationRecord
  STATUSES = %w[connecting connected left].freeze

  belongs_to :live_session
  belongs_to :user

  enum :status, STATUSES.index_by(&:itself), default: "connecting"

  validates :user_id, uniqueness: { scope: :live_session_id }
end
