# frozen_string_literal: true

# Sign in / sign out. Inherits new, create, and destroy from Devise, so the
# default behavior is unchanged: successful sign-in redirects (Turbo Drive
# swaps the page), a bad password recalls `new` with a flash alert.
#
# Override an action here only when you need custom behavior, e.g.:
#
#   def create
#     super do |user|
#       # runs after a successful sign-in
#     end
#   end
class SessionsController < Devise::SessionsController
  # POST /users/sign_in
  def create
    # Authenticate the submitted email/password. On failure this throws and
    # Warden recalls `new` (422 + flash alert) — the lines below never run.
    self.resource = warden.authenticate!(auth_options)

    # "Signed in successfully." (unless that translation is blanked out).
    set_flash_message!(:notice, :signed_in)

    # Write the user into the session so current_user / user_signed_in? work.
    sign_in(resource_name, resource)

    # Redirect (303) to after_sign_in_path_for — Turbo Drive swaps the page.
    respond_with resource, location: after_sign_in_path_for(resource)
  end
end
