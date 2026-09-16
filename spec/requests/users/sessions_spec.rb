# frozen_string_literal: true

require "rails_helper"

RSpec.describe "User sessions", type: :request do
  describe "GET /users/sign_in" do
    it "renders the Devise sign-in form" do
      get new_user_session_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("Log in")
    end
  end

  describe "POST /users/sign_in" do
    let!(:user) do
      User.create!(
        email: "test@example.com",
        password: "password123",
        confirmed_at: Time.current
      )
    end

    it "signs the user in with valid credentials" do
      post user_session_path, params: {
        user: { email: user.email, password: "password123" }
      }

      # 303 See Other is what lets Turbo Drive follow the redirect after a POST.
      expect(response).to have_http_status(:see_other)
      expect(response).to redirect_to(root_path)
    end

    it "re-renders the form with an alert when the password is wrong" do
      post user_session_path, params: {
        user: { email: user.email, password: "wrong-password" }
      }

      expect(response).to have_http_status(:unprocessable_content)
      expect(flash[:alert]).to be_present
    end
  end
end
