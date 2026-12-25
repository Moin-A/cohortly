# frozen_string_literal: true

module Types
  class QueryType < BaseObject
    field :viewer, UserType, description: "The signed-in user, or null."

    field :cohorts, [ CohortType ], null: false,
                                    description: "Cohorts you teach or are enrolled in, most recently updated first."

    field :cohort, CohortType, description: "A cohort you teach or are enrolled in; null otherwise." do
      argument :id, ID, required: true
    end

    field :activity, ActivityType, description: "An activity in a cohort you teach or are enrolled in; null otherwise." do
      argument :id, ID, required: true
    end

    def viewer = current_user

    def cohorts = Cohort.visible_to(current_user).with_attached_image.order(updated_at: :desc)

    # null for a cohort that doesn't exist or isn't yours, so outsiders can't
    # tell the two apart.
    def cohort(id:)
      cohort = Cohort.find_by(id:)
      cohort if cohort&.member?(current_user)
    end

    def activity(id:)
      activity = Activity.find_by(id:)
      activity if activity&.cohort&.member?(current_user)
    end
  end
end
