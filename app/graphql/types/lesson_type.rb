# frozen_string_literal: true

module Types
  class LessonType < BaseObject
    field :id, ID, null: false
    field :body, String
    field :duration_minutes, Int
  end
end
