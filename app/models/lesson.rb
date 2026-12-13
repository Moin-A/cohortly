# frozen_string_literal: true

# An activity learners read or watch on their own ("Read · 20 mins").
class Lesson < ApplicationRecord
  include Activitable

  validates :duration_minutes, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
end
