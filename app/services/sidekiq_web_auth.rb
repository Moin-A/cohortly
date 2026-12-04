# frozen_string_literal: true

# Username and password for the Sidekiq dashboard (/sidekiq) outside
# development. Both come from the environment (in the cluster, the
# sidekiq-web-secrets Secret). If either is missing, nobody gets in.
module SidekiqWebAuth
  USER_ENV = "SIDEKIQ_WEB_USER"
  PASSWORD_ENV = "SIDEKIQ_WEB_PASSWORD"

  def self.valid?(user, password)
    expected_user = ENV[USER_ENV].to_s
    expected_password = ENV[PASSWORD_ENV].to_s
    return false if expected_user.empty? || expected_password.empty?

    # & (not &&) so both comparisons always run: no timing hint about which failed.
    ActiveSupport::SecurityUtils.secure_compare(user.to_s, expected_user) &
      ActiveSupport::SecurityUtils.secure_compare(password.to_s, expected_password)
  end
end
