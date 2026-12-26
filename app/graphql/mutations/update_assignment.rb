# frozen_string_literal: true

module Mutations
  # The cohort's teacher writes an assignment's document. Students see it once
  # it's published (PublishAssignment).
  class UpdateAssignment < BaseMutation
    teacher_of Activity, by: :id

    argument :id, ID, description: "The activity's id."
    argument :instructions, String, description: "The document as HTML; empty clears it."

    field :activity, Types::ActivityType, description: "The activity after the change, or null if it was refused."
    field :errors, [ Types::ErrorType ], null: false

    def resolve(instructions:, **)
      raise GraphQL::ExecutionError.new(I18n.t("api.errors.not_found"), extensions: { code: "NOT_FOUND" }) unless activity.assignment?

      assignment = activity.assignment
      if assignment.update(instructions:)
        { activity:, errors: [] }
      else
        { activity: nil, errors: errors_for(assignment) }
      end
    end
  end
end
