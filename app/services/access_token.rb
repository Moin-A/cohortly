# frozen_string_literal: true

# Short-lived signed token (JWT, HS256) that the React app sends as
# "Authorization: Bearer ...". Only servers hold the key: JWT_SECRET if set
# (share it with another backend that must check tokens itself, like the
# embeddings service), otherwise a key derived from Rails' secret_key_base.
module AccessToken
  module_function

  def encode(user)
    now = Time.current.to_i
    JWT.encode({ sub: user.id.to_s, email: user.email, iat: now, exp: now + Globals::ACCESS_TOKEN_TTL.to_i }, secret, Globals::ACCESS_TOKEN_ALGORITHM)
  end

  # The payload, or nil if the token is malformed, tampered with or expired.
  def decode(token)
    JWT.decode(token.to_s, secret, true, algorithm: Globals::ACCESS_TOKEN_ALGORITHM).first
  rescue JWT::DecodeError
    nil
  end

  def secret
    ENV["JWT_SECRET"].presence || Rails.application.key_generator.generate_key("cohortly access tokens", 32)
  end
end
