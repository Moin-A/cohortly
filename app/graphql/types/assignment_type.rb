# frozen_string_literal: true

module Types
  class AssignmentType < BaseObject
    field :id, ID, null: false
    field :instructions, String, description: "The document, as HTML; null while it's blank."
    field :due_at, GraphQL::Types::ISO8601DateTime
  end
end
