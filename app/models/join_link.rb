# frozen_string_literal: true

# The link a teacher shares so students can join a cohort: /join/:token. The
# token is random, so nobody can guess another cohort's link. An inactive one
# no longer works.
class JoinLink < ApplicationRecord
  belongs_to :cohort

  has_secure_token
end
