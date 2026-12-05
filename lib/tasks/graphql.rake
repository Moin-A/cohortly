# frozen_string_literal: true

# bin/rails graphql:schema:dump writes schema.graphql, the copy of the API's
# shape that the React app (cohortly-ui) generates its types from. A spec
# fails if it's out of date.
require "graphql/rake_task"

GraphQL::RakeTask.new(schema_name: "CohortlySchema", idl_outfile: "schema.graphql", json_outfile: "tmp/schema.json")
