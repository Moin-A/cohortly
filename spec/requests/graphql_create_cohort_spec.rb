# frozen_string_literal: true

require "rails_helper"

RSpec.describe "GraphQL createCohort", type: :request do
  let(:teacher) { Teacher.create!(email: "teacher@example.com", password: "password123") }
  def json = response.parsed_body
  let(:create_cohort) do
    <<~GQL
      mutation($title: String!, $description: String, $startsAt: ISO8601DateTime, $endsAt: ISO8601DateTime) {
        createCohort(title: $title, description: $description, startsAt: $startsAt, endsAt: $endsAt) {
          cohort { id title description startsAt endsAt scheduleStatus imageUrl }
          errors { field message }
        }
      }
    GQL
  end

  def run(user, **variables)
    headers = user ? { "Authorization" => "Bearer #{AccessToken.encode(user)}" } : {}
    post "/graphql", params: { query: create_cohort, variables: }, headers:, as: :json
  end

  def result = json.dig("data", "createCohort")

  it "creates a cohort the teacher teaches" do
    run(teacher, title: "  Design Thinking  ", description: "Learn and apply it.",
                 startsAt: "2027-01-10T10:00:00Z", endsAt: "2027-02-10T10:00:00Z")

    expect(result["errors"]).to eq([])
    expect(result["cohort"]).to include(
      "title" => "Design Thinking", "description" => "Learn and apply it.",
      "startsAt" => "2027-01-10T10:00:00Z", "endsAt" => "2027-02-10T10:00:00Z",
      "scheduleStatus" => "upcoming", "imageUrl" => nil
    )
    expect(Cohort.find(result.dig("cohort", "id")).teacher).to eq(teacher)
  end

  it "needs only a title" do
    run(teacher, title: "Product Design")

    expect(result.dig("cohort", "title")).to eq("Product Design")
    expect(result.dig("cohort", "description")).to be_nil
  end

  it "hands back what's wrong, for the form" do
    run(teacher, title: " ", description: "a" * (Globals::COHORT_DESCRIPTION_MAX_LENGTH + 1),
                 startsAt: "2027-02-10T10:00:00Z", endsAt: "2027-01-10T10:00:00Z")

    expect(result["cohort"]).to be_nil
    expect(result["errors"].pluck("field")).to contain_exactly("title", "description", "endsAt")
    expect(Cohort.count).to eq(0)
  end

  it "refuses students and signed-out users" do
    run(Student.create!(email: "student@example.com", password: "password123"), title: "Nope")
    expect(json["errors"].first["extensions"]).to eq("code" => "FORBIDDEN")

    run(nil, title: "Nope")
    expect(json["errors"].first["extensions"]).to eq("code" => "UNAUTHENTICATED")

    expect(Cohort.count).to eq(0)
  end
end
