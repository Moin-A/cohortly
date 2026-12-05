# frozen_string_literal: true

require "rails_helper"

# Every Api controller that calls authenticate_user! accepts only a valid
# access token in "Authorization: Bearer ...". Checked through a throwaway
# controller that exists only in this spec.
RSpec.describe "API bearer authentication", type: :request do
  # rubocop:disable RSpec/LeakyConstantDeclaration -- needed for routing to find it
  class BearerProbeController < Api::BaseController
    before_action :authenticate_user!

    def show
      render json: { user_id: current_user.id }
    end
  end
  # rubocop:enable RSpec/LeakyConstantDeclaration

  let(:user) { User.create!(email: "bearer@example.com", password: "password123") }
  let(:token) { AccessToken.encode(user) }

  around do |example|
    with_routing do |routes|
      routes.draw { get "/probe", to: "bearer_probe#show" }
      example.run
    end
  end

  def probe(headers = {}) = get("/probe", headers:, as: :json)

  it "lets a valid token through as its user" do
    probe("Authorization" => "Bearer #{token}")

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body["user_id"]).to eq(user.id)
  end

  it "rejects a missing token" do
    probe

    expect(response).to have_http_status(:unauthorized)
    expect(response.parsed_body["error"]).to eq(I18n.t("api.errors.sign_in_first"))
  end

  it "rejects a tampered token" do
    probe("Authorization" => "Bearer #{token}x")

    expect(response).to have_http_status(:unauthorized)
  end

  it "rejects another scheme carrying a valid token" do
    probe("Authorization" => "Basic #{token}")

    expect(response).to have_http_status(:unauthorized)
  end

  it "rejects a valid token whose user was deleted" do
    issued = token
    user.destroy!
    probe("Authorization" => "Bearer #{issued}")

    expect(response).to have_http_status(:unauthorized)
  end

  it "rejects an expired token" do
    expired = token
    travel(Globals::ACCESS_TOKEN_TTL + 1.second) { probe("Authorization" => "Bearer #{expired}") }

    expect(response).to have_http_status(:unauthorized)
  end
end
