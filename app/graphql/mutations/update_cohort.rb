# frozen_string_literal: true

module Mutations
  # The cohort's teacher changes its details (Edit Cohort). Only the
  # arguments sent change; description: null clears it. The image has its
  # own REST endpoint (PUT/DELETE /api/cohorts/:id/image).
  class UpdateCohort < BaseMutation
    teacher_of Cohort, by: :id

    argument :id, ID
    argument :title, String, required: false
    argument :description, String, required: false
    argument :starts_at, GraphQL::Types::ISO8601DateTime, required: false
    argument :ends_at, GraphQL::Types::ISO8601DateTime, required: false

    argument :price_paise, Int, required: false, description: "0 for free. Above 0 needs a paid plan."
    argument :capacity, Int, required: false, description: "Seats, within the plan's (Cohort.maxCapacity)."

    field :cohort, Types::CohortType, description: "The cohort after the change, or null if it was refused."
    field :errors, [ Types::ErrorType ], null: false

    def resolve(**arguments)
      changes = arguments.except(:id)
      changes[:title] = changes[:title].strip if changes.key?(:title)
      changes[:description] = changes[:description]&.strip.presence if changes.key?(:description)

      if cohort.update(changes)
        { cohort:, errors: [] }
      else
        { cohort: nil, errors: errors_for(cohort) }
      end
    end
  end
end
