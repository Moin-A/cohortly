# frozen_string_literal: true

module Types
  class MutationType < BaseObject
    field :update_profile, mutation: Mutations::UpdateProfile
  end
end
