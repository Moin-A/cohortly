# frozen_string_literal: true

module Api
  # POST /api/users: sign up, signed in straight away (no email confirmation
  # for now). params[:role] ("teach" or "learn") picks Teacher or Student.
  class UsersController < BaseController
    def create
      user = user_class.new(user_params)

      if user.save
        render_tokens(RefreshToken.issue!(user), status: :created)
      else
        render json: { errors: user.errors.to_hash }, status: :unprocessable_content
      end
    end

    private

    # Only the classes in the list: never constantize what the client sends.
    def user_class
      Globals::USER_SIGN_UP_TYPES.fetch(params[:role].to_s, Globals::USER_DEFAULT_TYPE).constantize
    end

    def user_params
      params.permit(:name, :email, :password, :password_confirmation)
    end
  end
end
