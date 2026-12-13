# frozen_string_literal: true

module Types
  class QueryType < BaseObject
    field :viewer, UserType, description: "The signed-in user, or null."

    field :cohort, CohortType, description: "A cohort you teach or are enrolled in; null otherwise." do
      argument :id, ID, required: true
    end

    def viewer = current_user

    # null for a cohort that doesn't exist or isn't yours, so outsiders can't
    # tell the two apart.
    def cohort(id:)
      cohort = Cohort.find_by(id:)
      cohort if cohort&.member?(current_user)
    end
  end
end
