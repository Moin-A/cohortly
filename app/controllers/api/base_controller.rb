# frozen_string_literal: true

module Api
  # JSON endpoints for the React app (cohortly-ui). Requests are authenticated
  # by an access token (AccessToken) in "Authorization: Bearer ...", not by a
  # session, so there is no CSRF token. The refresh token travels in an
  # HttpOnly cookie that only the /api/session endpoints receive.
  class BaseController < ActionController::API
    include ActionController::Cookies
    include ActionController::HttpAuthentication::Token::ControllerMethods
    include AbstractController::Translation # t() for messages in config/locales

    # Live video (Cloudflare::Realtime) failing, for any action that calls it.
    # rescue_from checks the last handler first, so NotConfigured (a kind of
    # ApiError) must come after ApiError.
    rescue_from Cloudflare::Realtime::ApiError do
      render_error("live_session.video_unavailable", :bad_gateway)
    end
    rescue_from Cloudflare::Realtime::NotConfigured do
      render_error("live_session.video_not_configured", :service_unavailable)
    end

    # Recording a class (BrowserRecording) and its storage.
    rescue_from Video::StorageUnavailable do
      render_error("recording.storage_unavailable", :service_unavailable)
    end
    rescue_from BrowserRecording::Closed do
      render_error("recording.closed", :conflict)
    end
    rescue_from BrowserRecording::UnsupportedType do
      render_error("recording.unsupported_type", :unprocessable_content)
    end

    private

    def current_user
      return @current_user if defined?(@current_user)

      # Reads "Authorization: Bearer <token>"; nil if the header is missing or
      # uses another scheme.
      payload = authenticate_with_http_token { |token, _options| AccessToken.decode(token) }
      @current_user = payload && User.find(payload["sub"])
    rescue ActiveRecord::RecordNotFound # deleted while the token was still valid
      @current_user = nil
    end

    def authenticate_user!
      render json: { error: t("api.errors.sign_in_first") }, status: :unauthorized unless current_user
    end

    # For endpoints under /api/cohorts/:cohort_id that only the cohort's teacher
    # may use; run it after authenticate_user!. The teacher needs a live plan
    # (Teacher#plan_ended?); anyone outside the cohort doesn't learn it exists.
    # GraphQL's version is Mutations::BaseMutation.teacher_of.
    def set_cohort
      @cohort = Cohort.find_by(id: params.expect(:cohort_id))
      return render_error(:not_found, :not_found) unless cohort&.member?(current_user)
      return render_error(:teacher_only, :forbidden) unless cohort.taught_by?(current_user)

      render_error(:plan_ended, :forbidden) if cohort.teacher.plan_ended?
    end

    attr_reader :cohort

    # Signs the token's user in: a new access token in the body, and the
    # refresh token in the cookie.
    def render_tokens(refresh_token, status: :ok)
      user = refresh_token.user
      cookies[Globals::REFRESH_COOKIE] = refresh_token.cookie
      render json: {
        access_token: AccessToken.encode(user),
        expires_in: Globals::ACCESS_TOKEN_TTL.to_i,
        user: user.as_json(only: %i[id email name], methods: :role)
      }, status:
    end

    # A cohort's image. The URL is stable; opening it redirects to a
    # short-lived presigned link on the storage server. nil without one.
    def cohort_image_url(cohort)
      rails_blob_url(cohort.image) if cohort.image.attached?
    end

    # { error: "<message>" } from api.errors.<key> in config/locales/en.yml.
    def render_error(key, status)
      render json: { error: t("api.errors.#{key}") }, status:
    end

    def clear_refresh_cookie
      cookies.delete(Globals::REFRESH_COOKIE, path: Globals::REFRESH_COOKIE_PATH)
    end
  end
end
