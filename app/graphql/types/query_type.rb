# frozen_string_literal: true

module Types
  class QueryType < BaseObject
    field :viewer, UserType, description: "The signed-in user, or null."

    def viewer = current_user
  end
end
