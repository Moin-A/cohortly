# frozen_string_literal: true

module Types
  class MutationType < BaseObject
    field :update_profile, mutation: Mutations::UpdateProfile
    field :create_cohort, mutation: Mutations::CreateCohort
    field :update_cohort, mutation: Mutations::UpdateCohort
    field :submit_cohort, mutation: Mutations::SubmitCohort
    field :create_chapter, mutation: Mutations::CreateChapter
    field :delete_chapter, mutation: Mutations::DeleteChapter
    field :create_activity, mutation: Mutations::CreateActivity
    field :update_activity, mutation: Mutations::UpdateActivity
    field :update_assignment, mutation: Mutations::UpdateAssignment
    field :publish_assignment, mutation: Mutations::PublishAssignment
    field :delete_activity, mutation: Mutations::DeleteActivity
  end
end
