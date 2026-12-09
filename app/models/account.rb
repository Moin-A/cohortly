class Account < ApplicationRecord
  belongs_to :user
  has_many :cohorts, dependent: :destroy
  has_one_attached :medium
end
