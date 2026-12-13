# frozen_string_literal: true

# POST /graphql. Authenticated like the rest of the API: the access token in
# "Authorization: Bearer ..." decides context[:current_user]. No token means
# a signed-out request (viewer is null); a token that's expired or invalid gets
# a 401, so the app knows to refresh it and retry.
class GraphqlController < Api::BaseController
  before_action :reject_bad_token

  def execute
    result = CohortlySchema.execute(
      graphql_params[:query],
      variables:,
      operation_name: graphql_params[:operationName],
      context: { current_user:, base_url: request.base_url }
    )
    render json: result
  end

  private

  def reject_bad_token
    return if request.authorization.blank? || current_user

    render json: { error: t("api.errors.access_token_invalid") }, status: :unauthorized
  end

  # variables: {} permits any keys, since each query declares its own; the
  # schema then checks them against the query's variable types.
  def variables
    raw = graphql_params[:variables]
    case raw
    when ActionController::Parameters then raw.to_h
    when String then raw.present? ? JSON.parse(raw) : {}
    else {}
    end
  end

  def graphql_params
    params.permit(:query, :operationName, :variables, variables: {})
  end

  # A JSON object, or (from some clients) a JSON string.
end
