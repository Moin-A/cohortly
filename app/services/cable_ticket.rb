# frozen_string_literal: true

# A signed, short-lived ticket that opens one Action Cable connection as its
# user (ApplicationCable::Connection). The React app gets one from
# POST /api/cable_ticket with its access token, just before connecting.
# Signed by Rails' secret_key_base, so it can't be forged or edited; it
# expires after Globals::CABLE_TICKET_TTL.
module CableTicket
  module_function

  def issue(user)
    verifier.generate(user.id, expires_in: Globals::CABLE_TICKET_TTL, purpose: :cable)
  end

  # The ticket's user, or nil if it's missing, forged or expired.
  def user_for(ticket)
    user_id = ticket.present? && verifier.verified(ticket.to_s, purpose: :cable)
    user_id && User.find_by(id: user_id)
  end

  def verifier = Rails.application.message_verifier("cohortly cable tickets")
end
