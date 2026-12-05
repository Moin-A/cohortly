# frozen_string_literal: true

module Mutations
  # Changes the signed-in user's own profile.
  class UpdateProfile < BaseMutation
    argument :name, String, description: "Display name; empty clears it."

    field :viewer, Types::UserType, description: "The user after the change, or null if it was refused."
    field :errors, [ Types::ErrorType ], null: false

    def resolve(name:)
      user = require_user!

      if user.update(name: name.strip.presence)
        { viewer: user, errors: [] }
      else
        { viewer: nil, errors: errors_for(user) }
      end
    end
  end
end
