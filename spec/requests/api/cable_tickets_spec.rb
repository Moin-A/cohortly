# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API cable tickets", type: :request do
  let(:user) { Student.create!(email: "student@example.com", password: "password123") }

  it "gives a signed-in user a ticket for their own Action Cable connection" do
    post "/api/cable_ticket", headers: { "Authorization" => "Bearer #{AccessToken.encode(user)}" }, as: :json

    expect(response).to have_http_status(:created)
    expect(response.parsed_body["expires_in"]).to eq(Globals::CABLE_TICKET_TTL.to_i)
    expect(CableTicket.user_for(response.parsed_body["ticket"])).to eq(user)
  end

  it "needs a signed-in user" do
    post "/api/cable_ticket", as: :json

    expect(response).to have_http_status(:unauthorized)
  end
end
