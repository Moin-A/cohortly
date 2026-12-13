# frozen_string_literal: true

module Types
  # What an activity holds; the values are Activity::TYPES.
  class ActivityKindType < GraphQL::Schema::Enum
    graphql_name "ActivityKind"

    value "LIVE_SESSION", value: "LiveSession"
    value "LESSON", value: "Lesson"
    value "ASSIGNMENT", value: "Assignment"
    value "QUIZ", value: "Quiz"
  end
end
