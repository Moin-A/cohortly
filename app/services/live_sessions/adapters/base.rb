# frozen_string_literal: true

module LiveSessions
  module Adapters
    # What connecting looks like for anyone: find or create this person's
    # participant row, give it a fresh Cloudflare session, and record how it
    # ends. Subclasses say which participant type they write and what flows
    # through the session (pushed or pulled tracks).
    #
    # The row is always saved before Cloudflare is called, and Cloudflare is
    # never called inside a database transaction, so no lock is held while
    # waiting on the network.
    class Base
      attr_reader :live_session, :user

      def initialize(live_session:, user:, api: Cloudflare::Realtime::Api::Session.new)
        @live_session = live_session
        @user = user
        @api = api
      end

      def participant
        @participant ||= participant_class.find_or_initialize_by(live_session: live_session, user: user)
      end

      private

      attr_reader :api

      def participant_class = raise(NotImplementedError)

      # A reconnect reuses the row: the old Cloudflare session is dead, so the
      # new one replaces it.
      def open_cloudflare_session!
        participant.update!(status: "connecting", left_at: nil)
        participant.update!(cloudflare_session_id: api.create.session_id)
      end

      def connected!(**attributes)
        participant.update!(status: "connected", joined_at: participant.joined_at || Time.current, **attributes)
      end

      def left!
        participant.update!(status: "left", left_at: Time.current) if participant.persisted?
      end
    end
  end
end
