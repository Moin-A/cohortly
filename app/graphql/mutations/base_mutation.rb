# frozen_string_literal: true

module Mutations
  # Mutations return validation errors as data (errors: [{ field, message }])
  # and raise only for problems the form can't fix, like not being signed in.
  class BaseMutation < GraphQL::Schema::Mutation
    null false

    # For mutations only the cohort's teacher may run, like a before_action:
    # `teacher_of Chapter, by: :chapter_id` finds the chapter before resolve,
    # checks the signed-in user teaches its cohort, and makes it available
    # to resolve as `chapter`.
    def self.teacher_of(model, by:)
      name = model.model_name.element

      define_method(:authorized?) do |**args|
        record = model.find_by(id: args[by])
        require_teacher_of!(record.is_a?(Cohort) ? record : record&.cohort)
        instance_variable_set(:"@#{name}", record)
        super(**args)
      end

      attr_reader name
      private name
    end

    private

    def current_user = context[:current_user]

    def require_user!
      current_user || raise(GraphQL::ExecutionError.new(I18n.t("api.errors.sign_in_first"), extensions: { code: "UNAUTHENTICATED" }))
    end

    # Raises unless the signed-in user teaches the cohort. Outsiders get "not found",
    # so they can't tell it exists; its students get "only the teacher". A
    # teacher whose plan has ended can't change it (Teacher#plan_ended?).
    def require_teacher_of!(cohort)
      user = require_user!
      raise GraphQL::ExecutionError.new(I18n.t("api.errors.not_found"), extensions: { code: "NOT_FOUND" }) unless cohort&.member?(user)
      raise GraphQL::ExecutionError.new(I18n.t("api.errors.teacher_only"), extensions: { code: "FORBIDDEN" }) unless cohort.taught_by?(user)
      raise GraphQL::ExecutionError.new(I18n.t("api.errors.plan_ended"), extensions: { code: "PLAN_ENDED" }) if cohort.teacher.plan_ended?
    end

    def errors_for(record)
      record.errors.map { |error| { field: error.attribute.to_s.camelize(:lower), message: error.full_message } }
    end
  end
end
