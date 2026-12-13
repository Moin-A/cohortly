# frozen_string_literal: true

# A kind of activity (LiveSession, Lesson, Assignment, Quiz): each has one
# Activity row giving it a title and a place in a chapter.
module Activitable
  extend ActiveSupport::Concern

  included do
    has_one :activity, as: :activitable, touch: true, inverse_of: :activitable
  end
end
