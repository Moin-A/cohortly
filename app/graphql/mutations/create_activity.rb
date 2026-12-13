# frozen_string_literal: true

module Mutations
  # The cohort's teacher adds an activity at the end of a chapter: a live
  # session (planned, so "scheduled"), lesson, assignment or quiz. Its own
  # details (dates, durations) are filled in later.
  class CreateActivity < BaseMutation
    teacher_of Chapter, by: :chapter_id

    argument :chapter_id, ID
    argument :title, String
    argument :kind, Types::ActivityKindType

    field :activity, Types::ActivityType, description: "The new activity, or null if it was refused."
    field :errors, [ Types::ErrorType ], null: false

    def resolve(title:, kind:, **)
      activity = chapter.activities.new(title: title.strip, activitable: item_for(kind, chapter.cohort))

      if activity.save
        { activity:, errors: [] }
      else
        { activity: nil, errors: errors_for(activity) }
      end
    end

    private

    def item_for(kind, cohort)
      kind == "LiveSession" ? LiveSession.new(cohort:, status: "scheduled") : kind.constantize.new
    end
  end
end
