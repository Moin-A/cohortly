# frozen_string_literal: true

module Types
  # A chapter's slot: its title and place, and the lesson, quiz, assignment or
  # live session it holds (item).
  class ActivityType < BaseObject
    field :id, ID, null: false
    field :title, String, null: false
    field :position, Int, null: false
    field :item, ActivitableType, null: false

    def item = dataload_association(:activitable)
  end
end
