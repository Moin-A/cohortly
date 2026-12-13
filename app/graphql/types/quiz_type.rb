# frozen_string_literal: true

module Types
  class QuizType < BaseObject
    field :id, ID, null: false
    field :opens_at, GraphQL::Types::ISO8601DateTime
    field :duration_minutes, Int
  end
end
