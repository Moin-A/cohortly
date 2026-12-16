# frozen_string_literal: true

require "rails_helper"

RSpec.describe "GraphQL updateCohort", type: :request do
  let(:teacher) { Teacher.create!(email: "teacher@example.com", password: "password123") }
  let(:student) { Student.create!(email: "student@example.com", password: "password123") }
  let(:cohort) { Cohort.create!(teacher:, title: "Product Design", description: "Old description.") }
  let(:update_cohort) do
    <<~GQL
      mutation($id: ID!, $title: String, $description: String, $endsAt: ISO8601DateTime) {
        updateCohort(id: $id, title: $title, description: $description, endsAt: $endsAt) {
          cohort { title description canEdit }
          errors { field message }
        }
      }
    GQL
  end

  def run(user, **variables)
    headers = user ? { "Authorization" => "Bearer #{AccessToken.encode(user)}" } : {}
    post "/graphql", params: { query: update_cohort, variables: { id: cohort.id, **variables } }, headers:, as: :json
    response.parsed_body
  end

  it "changes only what's sent" do
    result = run(teacher, title: "  Product Design 101  ")

    expect(result.dig("data", "updateCohort")).to eq(
      "cohort" => { "title" => "Product Design 101", "description" => "Old description.", "canEdit" => true }, "errors" => []
    )
  end

  it "clears the description when sent null or blank" do
    run(teacher, description: nil)
    expect(cohort.reload.description).to be_nil

    cohort.update!(description: "Back again.")
    run(teacher, description: "  ")
    expect(cohort.reload.description).to be_nil
  end

  it "hands back what's wrong, and changes nothing" do
    cohort.update!(starts_at: Time.utc(2027, 2, 1))

    result = run(teacher, title: "", endsAt: "2027-01-01T00:00:00Z")

    expect(result.dig("data", "updateCohort", "errors").pluck("field")).to contain_exactly("title", "endsAt")
    expect(cohort.reload.title).to eq("Product Design")
  end

  it "lets only the cohort's teacher change it" do
    cohort.enrollments.create!(student:)
    expect(run(student, title: "Mine now").dig("errors", 0, "extensions", "code")).to eq("FORBIDDEN")

    outsider = Teacher.create!(email: "other@example.com", password: "password123")
    expect(run(outsider, title: "Mine now").dig("errors", 0, "extensions", "code")).to eq("NOT_FOUND")
    expect(run(nil, title: "Mine now").dig("errors", 0, "extensions", "code")).to eq("UNAUTHENTICATED")

    expect(cohort.reload.title).to eq("Product Design")
  end

  describe "price and seats" do
    let(:update_cohort) do
      <<~GQL
        mutation($id: ID!, $pricePaise: Int, $capacity: Int) {
          updateCohort(id: $id, pricePaise: $pricePaise, capacity: $capacity) {
            cohort { pricePaise currency capacity maxCapacity canCharge }
            errors { field message }
          }
        }
      GQL
    end

    it "sets both on a paid plan" do
      on_plan(teacher, "monthly")

      expect(run(teacher, pricePaise: 1_500_00, capacity: 30).dig("data", "updateCohort")).to eq(
        "cohort" => { "pricePaise" => 1_500_00, "currency" => "INR", "capacity" => 30, "maxCapacity" => 40, "canCharge" => true },
        "errors" => []
      )
    end

    it "says which field is wrong on Free" do
      errors = run(teacher, pricePaise: 1_500_00, capacity: 30).dig("data", "updateCohort", "errors")

      expect(errors.pluck("field")).to contain_exactly("pricePaise", "capacity")
    end

    it "doesn't tell students about the teacher's plan" do
      cohort.enrollments.create!(student:)
      post "/graphql", params: { query: %({ cohort(id: "#{cohort.id}") { maxCapacity canCharge } }) },
                       headers: { "Authorization" => "Bearer #{AccessToken.encode(student)}" }, as: :json

      expect(response.parsed_body.dig("data", "cohort")).to eq("maxCapacity" => nil, "canCharge" => false)
    end
  end
end
