# frozen_string_literal: true

require "rails_helper"

# Token auth for the React app (cohortly-ui). Signing in returns a short-lived
# access token (sent back as "Authorization: Bearer ...") and sets the refresh
# token as an HttpOnly cookie, used only to get new access tokens.
RSpec.describe "API auth", type: :request do
  let(:password) { "password123" }
  let!(:user) { User.create!(email: "member@example.com", password:) }

  def json = response.parsed_body

  def sign_in_as(email = user.email, pass = password)
    post "/api/session", params: { email:, password: pass }, as: :json
  end

  def bearer(token) = { "Authorization" => "Bearer #{token}" }

  def refresh_cookie_header = response.headers["Set-Cookie"].to_s.split("\n").find { _1.start_with?("#{Globals::REFRESH_COOKIE}=") }

  describe "POST /api/session" do
    it "returns an access token and the user, and sets the refresh cookie" do
      sign_in_as

      expect(response).to have_http_status(:ok)
      expect(json["user"]).to eq("id" => user.id, "email" => user.email, "name" => nil, "role" => user.role)
      expect(json["access_token"]).to be_present
      expect(json["expires_in"]).to eq(Globals::ACCESS_TOKEN_TTL.to_i)
      expect(refresh_cookie_header).to include("httponly", "samesite=strict", "path=#{Globals::REFRESH_COOKIE_PATH}")
    end

    it "rejects a wrong password" do
      sign_in_as(user.email, "wrong")

      expect(response).to have_http_status(:unauthorized)
      expect(json["error"]).to eq(I18n.t("api.errors.invalid_credentials"))
      expect(refresh_cookie_header).to be_nil
    end
  end

  describe "POST /api/session/refresh" do
    it "swaps the refresh cookie for a new access token and a new refresh cookie" do
      sign_in_as
      first_cookie = cookies[Globals::REFRESH_COOKIE.to_s]

      post "/api/session/refresh", as: :json

      expect(response).to have_http_status(:ok)
      expect(json["access_token"]).to be_present
      expect(json.dig("user", "email")).to eq(user.email)
      expect(cookies[Globals::REFRESH_COOKIE.to_s]).to be_present.and(satisfy { _1 != first_cookie })
    end

    it "is refused without a refresh cookie" do
      post "/api/session/refresh", as: :json

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "DELETE /api/session" do
    it "revokes the refresh token and clears the cookie" do
      sign_in_as
      delete "/api/session", as: :json

      expect(response).to have_http_status(:no_content)
      expect(cookies[Globals::REFRESH_COOKIE.to_s]).to be_blank
      expect(user.refresh_tokens.active).to be_empty
    end
  end

  describe "POST /api/users" do
    it "creates an account and signs in straight away (no email confirmation)" do
      post "/api/users", params: { email: "new@example.com", password:, password_confirmation: password }, as: :json

      expect(response).to have_http_status(:created)
      expect(json.dig("user", "email")).to eq("new@example.com")
      expect(json.dig("user", "role")).to eq("student")
      expect(json["access_token"]).to be_present
      expect(cookies[Globals::REFRESH_COOKIE.to_s]).to be_present
    end

    it "saves the name given at sign-up" do
      post "/api/users", params: { name: "Priya Raman", email: "priya@example.com", password:, password_confirmation: password },
                         as: :json

      expect(json.dig("user", "name")).to eq("Priya Raman")
    end

    it "makes a Teacher or a Student from the role picked at sign-up" do
      Globals::USER_SIGN_UP_TYPES.each do |role, type|
        email = "#{role}@example.com"
        post "/api/users", params: { email:, password:, password_confirmation: password, role: }, as: :json

        expect(User.find_by!(email:).type).to eq(type)
      end
    end

    it "makes a Student when the role is missing or unknown" do
      [ nil, "Admin" ].each_with_index do |role, i|
        email = "user#{i}@example.com"
        post "/api/users", params: { email:, password:, password_confirmation: password, role: }.compact, as: :json

        expect(User.find_by!(email:).type).to eq(Globals::USER_DEFAULT_TYPE)
      end
    end

    it "returns field errors" do
      post "/api/users", params: { email: user.email, password: "x", password_confirmation: "y" }, as: :json

      expect(response).to have_http_status(:unprocessable_content)
      expect(json.fetch("errors").keys).to include("email", "password")
    end
  end
end
