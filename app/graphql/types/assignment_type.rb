# frozen_string_literal: true

module Types
  class AssignmentType < BaseObject
    field :id, ID, null: false
    field :instructions, String
    field :due_at, GraphQL::Types::ISO8601DateTime
  end
end
