# frozen_string_literal: true

module Api
  #   POST   /api/session          sign in       → access token + refresh cookie
  #   POST   /api/session/refresh  new tokens    (page load, or the access token expired)
  #   POST   /api/session/exchange a one-time code from a Rails page (JoinsController)
  #   DELETE /api/session          sign out      revokes the refresh token
  class SessionsController < BaseController
    def create
      # Devise lowercases and strips the email itself (case_insensitive_keys,
      # strip_whitespace_keys in config/initializers/devise.rb).
      user = User.find_for_authentication(email: session_params[:email])

      if user&.valid_password?(session_params[:password]) && user.active_for_authentication?
        render_tokens(RefreshToken.issue!(user))
      else
        render json: { error: t("api.errors.invalid_credentials") }, status: :unauthorized
      end
    end

    def refresh
      token = RefreshToken.rotate!(cookies[Globals::REFRESH_COOKIE])

      if token
        render_tokens(token)
      else
        clear_refresh_cookie
        render json: { error: t("api.errors.session_expired") }, status: :unauthorized
      end
    end

    def exchange
      token = RefreshToken.exchange!(params[:token].to_s)

      if token
        render_tokens(token)
      else
        render json: { error: t("api.errors.session_expired") }, status: :unauthorized
      end
    end

    def destroy
      RefreshToken.revoke(cookies[Globals::REFRESH_COOKIE]) if cookies[Globals::REFRESH_COOKIE]
      clear_refresh_cookie
      head :no_content
    end

    private

    def session_params
      params.permit(:email, :password)
    end
  end
end
