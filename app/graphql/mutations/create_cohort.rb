# frozen_string_literal: true

module Mutations
  # A teacher creates a cohort they teach (Create Cohort, step 1). The image
  # is uploaded afterwards over REST (PUT /api/cohorts/:id/image), since
  # GraphQL has no standard way to send a file.
  class CreateCohort < BaseMutation
    argument :title, String
    argument :description, String, required: false
    argument :starts_at, GraphQL::Types::ISO8601DateTime, required: false
    argument :ends_at, GraphQL::Types::ISO8601DateTime, required: false

    field :cohort, Types::CohortType, description: "The new cohort, or null if it was refused."
    field :errors, [ Types::ErrorType ], null: false

    def resolve(title:, **attributes)
      teacher = require_teacher!
      cohort = teacher.cohorts.new(title: title.strip, description: attributes[:description]&.strip.presence,
                                   starts_at: attributes[:starts_at], ends_at: attributes[:ends_at])

      if cohort.save
        { cohort:, errors: [] }
      else
        { cohort: nil, errors: errors_for(cohort) }
      end
    end

    private

    def require_teacher!
      user = require_user!
      return user if user.is_a?(Teacher)

      raise GraphQL::ExecutionError.new(I18n.t("api.errors.teachers_only"), extensions: { code: "FORBIDDEN" })
    end
  end
end
