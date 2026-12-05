# frozen_string_literal: true

module Types
  class UserType < BaseObject
    description "A Cohortly user."

    field :id, ID, null: false
    field :email, String, null: false
    field :name, String, description: "Display name; null until the user sets one."

    # Users can only see themselves for now. Roles will widen this.
    def self.authorized?(user, context)
      super && user == context[:current_user]
    end
  end
end
