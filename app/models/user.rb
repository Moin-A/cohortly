class User < ApplicationRecord
  # Include default devise modules. Others available are:
  # :lockable, :timeoutable, :trackable and :omniauthable
  # :confirmable is off for now: new users can sign in straight away. Its
  # columns stay in the users table, so turning it back on is one word here
  # (plus an email service in production).
  devise :database_authenticatable, :registerable,
         :recoverable, :rememberable, :validatable

  has_many :media_files, dependent: :destroy
  has_many :refresh_tokens, dependent: :delete_all
  has_many :live_session_participants, dependent: :destroy
  has_many :live_sessions, through: :live_session_participants

  # Carries a sign-in from a Rails page to the React app, once: signing in adds
  # a refresh token, and the code no longer matches.
  generates_token_for :sign_in, expires_in: Globals::SIGN_IN_TOKEN_TTL do
    refresh_tokens.maximum(:id)
  end

  # "teacher" or "student"; nil for an account that is neither.
  def role = type&.underscore

  validates :name, length: { maximum: Globals::USER_NAME_MAX_LENGTH }
end
