# frozen_string_literal: true

require "rails_helper"

RSpec.describe "POST /graphql", type: :request do
  let(:user) { User.create!(email: "gql@example.com", password: "password123", name: "Ada") }
  let(:auth) { { "Authorization" => "Bearer #{AccessToken.encode(user)}" } }

  def json = response.parsed_body

  def graphql(query, variables: {}, headers: {})
    post "/graphql", params: { query:, variables: }, headers:, as: :json
  end

  update_profile = <<~GQL
    mutation($name: String!) {
      updateProfile(name: $name) { viewer { name } errors { field message } }
    }
  GQL

  describe "viewer" do
    it "is the signed-in user" do
      graphql("{ viewer { id email name } }", headers: auth)

      expect(json.dig("data", "viewer")).to eq("id" => user.id.to_s, "email" => user.email, "name" => "Ada")
    end

    it "is null without a token" do
      graphql("{ viewer { id } }")

      expect(response).to have_http_status(:ok)
      expect(json.dig("data", "viewer")).to be_nil
    end

    it "answers 401 to an expired token, so the app refreshes and retries" do
      expired = auth
      travel(Globals::ACCESS_TOKEN_TTL + 1.second) { graphql("{ viewer { id } }", headers: expired) }

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "updateProfile" do
    it "changes the name" do
      graphql(update_profile, variables: { name: "  Grace  " }, headers: auth)

      expect(json.dig("data", "updateProfile")).to eq("viewer" => { "name" => "Grace" }, "errors" => [])
      expect(user.reload.name).to eq("Grace")
    end

    it "accepts variables sent as a JSON string" do
      post "/graphql", params: { query: update_profile, variables: { name: "Lin" }.to_json }, headers: auth, as: :json

      expect(user.reload.name).to eq("Lin")
    end

    it "clears the name when given an empty one" do
      graphql(update_profile, variables: { name: " " }, headers: auth)

      expect(user.reload.name).to be_nil
    end

    it "returns a too-long name as a field error" do
      graphql(update_profile, variables: { name: "x" * (Globals::USER_NAME_MAX_LENGTH + 1) }, headers: auth)

      result = json.dig("data", "updateProfile")
      expect(result["viewer"]).to be_nil
      expect(result["errors"].pluck("field")).to eq([ "name" ])
      expect(user.reload.name).to eq("Ada")
    end

    it "refuses when signed out" do
      graphql(update_profile, variables: { name: "Eve" })

      expect(json.dig("errors", 0, "extensions", "code")).to eq("UNAUTHENTICATED")
    end
  end

  it "keeps schema.graphql in sync with the schema (bin/rails graphql:schema:dump)" do
    expect(Rails.root.join("schema.graphql").read).to eq(CohortlySchema.to_definition)
  end
end
