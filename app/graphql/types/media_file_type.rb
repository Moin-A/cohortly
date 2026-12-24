# frozen_string_literal: true

module Types
  class MediaFileType < BaseObject
    description "A recording of a class."

    field :id, ID, null: false
  end
end
