# frozen_string_literal: true

# Long-lived credential that buys new access tokens (AccessToken). The token
# itself only lives in the browser's HttpOnly cookie; this table keeps its
# SHA-256 digest, so a leaked database can't be used to sign in.
#
# Every use rotates it: the presented token is revoked and a new one issued.
# Seeing a revoked token again means it was copied (the real browser already
# moved on), so every session of that user is revoked. Just after a rotation
# a second use is allowed, because two tabs reloading at once both send the
# same cookie.
class RefreshToken < ApplicationRecord
  belongs_to :user

  before_validation :generate_secret_and_expiry, on: :create

  scope :active, -> { where(revoked_at: nil).where(expires_at: Time.current..) }

  def self.digest(raw) = OpenSSL::Digest::SHA256.hexdigest(raw.to_s)

  def self.generate_secret = SecureRandom.urlsafe_base64(Globals::REFRESH_TOKEN_BYTES)

  def self.issue!(user) = create!(user:)

  # For a one-time sign-in code (User.generates_token_for :sign_in), or nil if
  # it's wrong, expired or used. The user is locked before the code is checked,
  # so only one of two requests can use it.
  def self.exchange!(code)
    transaction do
      user = User.lock.find_by_token_for(:sign_in, code)
      issue!(user) if user
    end
  end

  # The replacement token, or nil if this one is unknown, expired, or reused
  # after the grace period.
  def self.rotate!(raw)
    token = find_by(token_digest: digest(raw))
    return if token.nil? || token.expires_at.past?

    if token.revoked_at
      return issue!(token.user) if token.revoked_at > Globals::REFRESH_TOKEN_REUSE_GRACE.ago

      token.user.refresh_tokens.active.update_all(revoked_at: Time.current)
      return
    end

    transaction do
      token.update!(revoked_at: Time.current)
      issue!(token.user)
    end
  end

  def self.revoke(raw)
    find_by(token_digest: digest(raw))&.update!(revoked_at: Time.current)
  end

  # The secret itself, created with a new token; never saved, so a token
  # loaded from the database has none (nil).
  def raw_token
    @raw_token ||= self.class.generate_secret if new_record?
    @raw_token
  end

  # How the browser stores a freshly issued token. HttpOnly: JavaScript can't
  # read it. SameSite=Strict: other sites can't make the browser send it.
  # Path: only /api/session/... receives it.
  def cookie
    {
      value: raw_token,
      httponly: true,
      same_site: :strict,
      secure: Rails.env.production?,
      path: Globals::REFRESH_COOKIE_PATH,
      expires: expires_at
    }
  end

  private

  def generate_secret_and_expiry
    self.token_digest = self.class.digest(raw_token)
    self.expires_at = Globals::REFRESH_TOKEN_LIFETIME.from_now
  end
end
