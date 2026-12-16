# frozen_string_literal: true

module Types
  class CohortType < BaseObject
    description "A cohort, with its chapters and their activities in order."

    field :id, ID, null: false
    field :title, String, null: false
    field :description, String
    field :starts_at, GraphQL::Types::ISO8601DateTime
    field :ends_at, GraphQL::Types::ISO8601DateTime
    field :schedule_status, String, null: false, description: "upcoming, ongoing or past, from the dates."
    field :image_url, String, description: "Opens the cohort's image (redirects to storage); null without one."
    field :updated_at, GraphQL::Types::ISO8601DateTime, null: false
    field :student_count, Int, null: false, description: "Students actively enrolled."
    field :can_edit, Boolean, null: false, description: "Whether you can change it: you teach it, and your plan hasn't ended."
    field :chapters, [ ChapterType ], null: false

    # Only its teacher and actively enrolled students can see a cohort.
    def self.authorized?(cohort, context)
      super && cohort.member?(context[:current_user])
    end

    def image_url
      return unless object.image.attached?

      Rails.application.routes.url_helpers.rails_blob_url(object.image, host: context[:base_url])
    end

    def chapters = dataload_association(:chapters)

    def student_count = object.enrollments.active.count

    def can_edit = object.taught_by?(current_user) && !object.teacher.plan_ended?
  end
end
