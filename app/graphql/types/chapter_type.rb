# frozen_string_literal: true

module Types
  class ChapterType < BaseObject
    field :id, ID, null: false
    field :title, String, null: false
    field :position, Int, null: false
    field :activities, [ ActivityType ], null: false

    def activities = dataload_association(:activities)
  end
end
