# frozen_string_literal: true

module Mutations
  # The cohort's teacher removes a chapter, with its activities.
  class DeleteChapter < BaseMutation
    teacher_of Chapter, by: :id

    argument :id, ID

    field :id, ID, null: false, description: "The removed chapter's id."

    def resolve(id:)
      chapter.destroy!
      { id: }
    end
  end
end
