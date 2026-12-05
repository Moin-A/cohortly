# frozen_string_literal: true

module Api
  # POST /api/users: sign up, signed in straight away (no email confirmation
  # for now).
  class UsersController < BaseController
    def create
      user = User.new(user_params)

      if user.save
        render_tokens(RefreshToken.issue!(user), status: :created)
      else
        render json: { errors: user.errors.to_hash }, status: :unprocessable_content
      end
    end

    private

    def user_params
      params.permit(:name, :email, :password, :password_confirmation)
    end
  end
end
