# frozen_string_literal: true

module Mutations
  # The cohort's teacher shows an assignment's draft to the students.
  class PublishAssignment < BaseMutation
    teacher_of Activity, by: :id

    argument :id, ID, description: "The activity's id."

    field :activity, Types::ActivityType, description: "The activity after the change, or null if it was refused."
    field :errors, [ Types::ErrorType ], null: false

    def resolve(**)
      raise GraphQL::ExecutionError.new(I18n.t("api.errors.not_found"), extensions: { code: "NOT_FOUND" }) unless activity.assignment?

      assignment = activity.assignment
      if assignment.publish
        { activity:, errors: [] }
      else
        { activity: nil, errors: errors_for(assignment) }
      end
    end
  end
end
