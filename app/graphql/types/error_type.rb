# frozen_string_literal: true

module Types
  # A validation problem a mutation hands back as data, for the form to show.
  class ErrorType < BaseObject
    field :field, String, null: false, description: "The input it's about, in camelCase (\"name\")."
    field :message, String, null: false
  end
end
