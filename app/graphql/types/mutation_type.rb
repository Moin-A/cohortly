# frozen_string_literal: true

module Types
  class MutationType < BaseObject
    field :update_profile, mutation: Mutations::UpdateProfile
    field :create_cohort, mutation: Mutations::CreateCohort
    field :update_cohort, mutation: Mutations::UpdateCohort
  end
end
