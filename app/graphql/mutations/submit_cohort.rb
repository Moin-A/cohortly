# frozen_string_literal: true

module Mutations
  # The last step of the cohort form: publishes the cohort and gives it the
  # link to share (Cohort.joinUrl). Submitting again keeps the same link.
  class SubmitCohort < BaseMutation
    teacher_of Cohort, by: :id

    argument :id, ID

    field :cohort, Types::CohortType, description: "The published cohort, or null if it was refused."
    field :errors, [ Types::ErrorType ], null: false

    def resolve(**)
      if cohort.submit
        { cohort:, errors: [] }
      else
        { cohort: nil, errors: errors_for(cohort) }
      end
    end
  end
end
