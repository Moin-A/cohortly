# frozen_string_literal: true

module Types
  class CohortType < BaseObject
    description "A cohort, with its chapters and their activities in order."

    field :id, ID, null: false
    field :title, String, null: false
    field :description, String
    field :starts_at, GraphQL::Types::ISO8601DateTime
    field :ends_at, GraphQL::Types::ISO8601DateTime
    field :status, String, null: false, description: "draft until its teacher submits it, then published."
    field :join_url, String, description: "For its teacher: the link to share with students. Null until submitted, or when switched off."
    field :schedule_status, String, null: false, description: "upcoming, ongoing or past, from the dates."
    field :image_url, String, description: "Opens the cohort's image (redirects to storage); null without one."
    field :updated_at, GraphQL::Types::ISO8601DateTime, null: false
    field :student_count, Int, null: false, description: "Students actively enrolled."
    field :price_paise, Int, null: false, description: "What a student pays to join, in paise; 0 is free."
    field :currency, String, null: false
    field :capacity, Int, description: "Seats for students; null until the teacher sets it."
    field :max_capacity, Int, description: "For its teacher: the most seats their plan leaves for it. Null means no cap."
    field :can_charge, Boolean, null: false, description: "Whether your plan lets you set a price on it."
    field :can_edit, Boolean, null: false, description: "Whether you can change it: you teach it, and your plan hasn't ended."
    field :live_session, LiveSessionType, description: "The class that's on now. While it's still starting, only its teacher sees it."
    field :live_sessions, [ LiveSessionType ], null: false, description: "All its classes, oldest first."
    field :chapters, [ ChapterType ], null: false

    # Only its teacher and actively enrolled students can see a cohort.
    def self.authorized?(cohort, context)
      super && cohort.member?(context[:current_user])
    end

    def image_url
      return unless object.image.attached?

      Rails.application.routes.url_helpers.rails_blob_url(object.image, host: context[:base_url])
    end

    def join_url
      link = object.join_link if object.taught_by?(current_user)
      "#{Rails.configuration.x.public_url}/join/#{link.token}" if link&.active?
    end

    def live_session
      object.current_live_session if object.current_live_session&.open_to?(current_user)
    end

    def live_sessions = object.live_sessions.order(:id)

    def chapters = dataload_association(:chapters)

    def student_count = object.enrollments.active.count

    def max_capacity
      object.max_capacity if object.taught_by?(current_user)
    end

    def can_charge = object.taught_by?(current_user) && object.can_charge?

    def can_edit = object.taught_by?(current_user) && !object.teacher.plan_ended?
  end
end
