# frozen_string_literal: true

module Mutations
  # The cohort's teacher adds a chapter, at the end of the cohort.
  class CreateChapter < BaseMutation
    teacher_of Cohort, by: :cohort_id

    argument :cohort_id, ID
    argument :title, String

    field :chapter, Types::ChapterType, description: "The new chapter, or null if it was refused."
    field :errors, [ Types::ErrorType ], null: false

    def resolve(title:, **)
      chapter = cohort.chapters.new(title: title.strip)

      if chapter.save
        { chapter:, errors: [] }
      else
        { chapter: nil, errors: errors_for(chapter) }
      end
    end
  end
end
