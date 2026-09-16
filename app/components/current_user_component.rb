# frozen_string_literal: true

# Shows who is signed in plus a sign-out button.
#
# Renders nothing when no user is present (see `render?`), so it is safe to drop
# into any view or layout without wrapping it in `if user_signed_in?`.
#
# Devise's `current_user` helper is not available inside a component, so the
# user is passed in explicitly:
#
#   <%= render CurrentUserComponent.new(current_user: current_user) %>
class CurrentUserComponent < ViewComponent::Base
  def initialize(current_user:)
    @current_user = current_user
    # Load this user's existing media file if they have one (so its attached
    # image can render), otherwise build a new one for the form.
    @media_file = MediaFile.find_or_initialize_by(user: current_user)
  end

  def render?
    current_user.present?
  end

  private

  attr_reader :current_user
end
