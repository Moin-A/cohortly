# frozen_string_literal: true

module Mutations
  # The cohort's teacher removes an activity, with its lesson, quiz,
  # assignment or live session.
  class DeleteActivity < BaseMutation
    teacher_of Activity, by: :id

    argument :id, ID

    field :id, ID, null: false, description: "The removed activity's id."

    def resolve(id:)
      activity.destroy!
      { id: }
    end
  end
end
