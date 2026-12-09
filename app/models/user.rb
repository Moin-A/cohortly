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

  validates :name, length: { maximum: Globals::USER_NAME_MAX_LENGTH }
end
