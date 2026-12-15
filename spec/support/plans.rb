# frozen_string_literal: true

# The test database is built from schema.rb, which has no plan rows, and
# every Teacher is subscribed to Free when created.
RSpec.configure do |config|
  config.before(:suite) { Plan.seed! }
end
