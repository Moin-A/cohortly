# frozen_string_literal: true

# A teacher's cohort. Membership (enrollments, invite links, payments) comes
# later; for now a cohort only owns its live sessions.
class Cohort < ApplicationRecord
  belongs_to :account
  has_many :live_sessions, dependent: :destroy

  validates :title, presence: true
end
