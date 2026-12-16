# frozen_string_literal: true

# The test database is built from schema.rb, which has no plan rows, and
# every Teacher is subscribed to Free when created.
module PlanHelpers
  # Moves the teacher onto another plan, for specs that need more than Free
  # allows (1 cohort, 3 chapters in it, 3 activities in each).
  def on_plan(teacher, key)
    teacher.subscribe_to!(Plan.find_by!(key:))
    teacher.reload
  end
end

RSpec.configure do |config|
  config.before(:suite) { Plan.seed! }
  config.include PlanHelpers
end
