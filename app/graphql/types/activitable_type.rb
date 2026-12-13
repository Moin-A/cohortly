# frozen_string_literal: true

module Types
  # What an activity holds. Ask for each kind's fields with
  # "... on Quiz { opensAt }"; __typename says which kind it is.
  class ActivitableType < GraphQL::Schema::Union
    possible_types LessonType, QuizType, AssignmentType, LiveSessionType

    TYPES = {
      Lesson => LessonType,
      Quiz => QuizType,
      Assignment => AssignmentType,
      LiveSession => LiveSessionType
    }.freeze

    def self.resolve_type(object, _context) = TYPES.fetch(object.class)
  end
end
