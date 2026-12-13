# frozen_string_literal: true

# An ordered row within its parent (a chapter in its cohort, an activity in
# its chapter): a new row goes to the end unless given a position. The
# unique index on [parent, position] keeps two rows from sharing a place.
module Positioned
  extend ActiveSupport::Concern

  class_methods do
    # The column naming the parent, e.g. positioned_within :cohort_id.
    def positioned_within(column)
      define_method(:position_scope) { self.class.where(column => self[column]) }
    end
  end

  included do
    before_validation :append_to_end, on: :create, if: -> { position.nil? }
    validates :position, presence: true, numericality: { only_integer: true, greater_than: 0 }
  end

  private

  def append_to_end
    self.position = (position_scope.maximum(:position) || 0) + 1
  end
end
