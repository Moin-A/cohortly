# frozen_string_literal: true

module Mutations
  # The cohort's teacher renames an activity. Its kind can't change: a live
  # session, lesson, assignment and quiz each have their own table.
  class UpdateActivity < BaseMutation
    teacher_of Activity, by: :id

    argument :id, ID
    argument :title, String

    field :activity, Types::ActivityType, description: "The activity after the change, or null if it was refused."
    field :errors, [ Types::ErrorType ], null: false

    def resolve(title:, **)
      if activity.update(title: title.strip)
        { activity:, errors: [] }
      else
        { activity: nil, errors: errors_for(activity) }
      end
    end
  end
end
