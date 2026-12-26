# frozen_string_literal: true

module Types
  class AssignmentType < BaseObject
    field :id, ID, null: false
    field :instructions, String, description: "The document, as HTML; null while it's blank. The teacher gets their draft, students what's published."
    field :status, String, description: "draft, published or unpublished changes; null unless you're the teacher."
    field :due_at, GraphQL::Types::ISO8601DateTime

    def instructions = teacher? ? object.latest_instructions : object.published_instructions

    def status = (object.status if teacher?)

    private

    def teacher? = object.activity.cohort.taught_by?(current_user)
  end
end
