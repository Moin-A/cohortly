# frozen_string_literal: true

# A timed test ("Test" in the UI). Questions and scores come later.
class Quiz < ApplicationRecord
  include Activitable

  validates :duration_minutes, numericality: { only_integer: true, greater_than: 0 }, allow_nil: true
end
