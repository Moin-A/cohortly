# frozen_string_literal: true

# The one participant who publishes: their track_names are what students pull.
class LiveSessionParticipant::Teacher < LiveSessionParticipant
  validates :live_session_id, uniqueness: { conditions: -> { where(type: name) } }
end
