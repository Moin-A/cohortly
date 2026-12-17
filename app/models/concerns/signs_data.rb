# frozen_string_literal: true

# For classes without a table that send data to the browser and need to know it
# comes back unchanged. Signed, not secret: the browser can read it. Records
# have their own: generates_token_for and signed_id.
module SignsData
  private

  # The class's name gives each one its own key, so data signed by one isn't
  # accepted by another.
  def verifier = Rails.application.message_verifier(self.class.name)
end
