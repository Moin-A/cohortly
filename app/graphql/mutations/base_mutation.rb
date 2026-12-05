# frozen_string_literal: true

module Mutations
  # Mutations return validation errors as data (errors: [{ field, message }])
  # and raise only for problems the form can't fix, like not being signed in.
  class BaseMutation < GraphQL::Schema::Mutation
    null false

    private

    def current_user = context[:current_user]

    def require_user!
      current_user || raise(GraphQL::ExecutionError.new(I18n.t("api.errors.sign_in_first"), extensions: { code: "UNAUTHENTICATED" }))
    end

    def errors_for(record)
      record.errors.map { |error| { field: error.attribute.to_s.camelize(:lower), message: error.full_message } }
    end
  end
end
