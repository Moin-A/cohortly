# frozen_string_literal: true

module Mutations
  # The cohort's teacher changes its details (Edit Cohort). Only the
  # arguments sent change; description: null clears it. The image has its
  # own REST endpoint (PUT/DELETE /api/cohorts/:id/image).
  class UpdateCohort < BaseMutation
    argument :id, ID
    argument :title, String, required: false
    argument :description, String, required: false
    argument :starts_at, GraphQL::Types::ISO8601DateTime, required: false
    argument :ends_at, GraphQL::Types::ISO8601DateTime, required: false

    field :cohort, Types::CohortType, description: "The cohort after the change, or null if it was refused."
    field :errors, [ Types::ErrorType ], null: false

    def resolve(id:, **changes)
      cohort = taught_cohort!(id)
      changes[:title] = changes[:title].strip if changes.key?(:title)
      changes[:description] = changes[:description]&.strip.presence if changes.key?(:description)

      if cohort.update(changes)
        { cohort:, errors: [] }
      else
        { cohort: nil, errors: errors_for(cohort) }
      end
    end

    private

    # Outsiders get "not found", so they can't tell the cohort exists;
    # its students get "only the teacher".
    def taught_cohort!(id)
      user = require_user!
      cohort = Cohort.find_by(id:)
      raise GraphQL::ExecutionError.new(I18n.t("api.errors.not_found"), extensions: { code: "NOT_FOUND" }) unless cohort&.member?(user)
      return cohort if cohort.taught_by?(user)

      raise GraphQL::ExecutionError.new(I18n.t("api.errors.teacher_only"), extensions: { code: "FORBIDDEN" })
    end
  end
end
