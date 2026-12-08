# frozen_string_literal: true

# GraphQL API for the React app (POST /graphql, GraphqlController). App data
# lives here; signing in, refreshing and signing out stay REST
# (/api/session), because they handle the refresh-token cookie.
class CohortlySchema < GraphQL::Schema
  query Types::QueryType
  mutation Types::MutationType

  # Batches the database lookups of nested fields (no N+1 queries).
  use GraphQL::Dataloader

  # One request can't ask for an arbitrarily deep or large result.
  max_depth Globals::GRAPHQL_MAX_DEPTH
  max_complexity Globals::GRAPHQL_MAX_COMPLEXITY

  # An object whose type's authorized? says no comes back as an error, not data.
  def self.unauthorized_object(error)
    raise GraphQL::ExecutionError, I18n.t("api.errors.not_allowed", type: error.type.graphql_name)
  end
end
