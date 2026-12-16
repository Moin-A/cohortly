# frozen_string_literal: true

require "rails_helper"

RSpec.describe "GraphQL submitCohort", type: :request do
  let(:teacher) { Teacher.create!(email: "teacher@example.com", password: "password123") }
  let(:student) { Student.create!(email: "student@example.com", password: "password123") }
  let(:cohort) { Cohort.create!(teacher:, title: "Product Design", capacity: 20) }

  def graphql(user, query)
    headers = user ? { "Authorization" => "Bearer #{AccessToken.encode(user)}" } : {}
    post("/graphql", params: { query: }, headers:, as: :json)
    response.parsed_body
  end

  def submit(user)
    graphql(user, %(mutation { submitCohort(id: "#{cohort.id}") { cohort { status joinUrl } errors { field message } } }))
  end

  it "publishes the cohort and returns its link" do
    result = submit(teacher)

    expect(result.dig("data", "submitCohort")).to eq(
      "cohort" => { "status" => "published", "joinUrl" => "https://cohortly.test/join/#{cohort.reload.join_link.token}" }, "errors" => []
    )
    expect(cohort).to be_published
  end

  it "keeps the same link when submitted again" do
    first = submit(teacher).dig("data", "submitCohort", "cohort", "joinUrl")

    expect(submit(teacher).dig("data", "submitCohort", "cohort", "joinUrl")).to eq(first)
    expect(JoinLink.count).to eq(1)
  end

  it "needs seats first" do
    cohort.update!(capacity: nil)

    expect(submit(teacher).dig("data", "submitCohort")).to eq(
      "cohort" => nil, "errors" => [ { "field" => "capacity", "message" => "Seats need to be set before students can join" } ]
    )
    expect(cohort.reload).to be_draft
    expect(JoinLink.count).to eq(0)
  end

  it "is only for the cohort's teacher" do
    cohort.enrollments.create!(student:)

    expect(submit(nil).dig("errors", 0, "extensions", "code")).to eq("UNAUTHENTICATED")
    expect(submit(student).dig("errors", 0, "extensions", "code")).to eq("FORBIDDEN")
    expect(cohort.reload).to be_draft
  end

  it "shows the link to the teacher only, and not once it's switched off" do
    cohort.submit
    cohort.enrollments.create!(student:)
    query = %({ cohort(id: "#{cohort.id}") { joinUrl } })

    expect(graphql(student, query).dig("data", "cohort")).to eq("joinUrl" => nil)
    expect(graphql(teacher, query).dig("data", "cohort", "joinUrl")).to be_present

    cohort.join_link.update!(active: false)
    expect(graphql(teacher, query).dig("data", "cohort")).to eq("joinUrl" => nil)
  end

  it "doesn't let a published cohort lose its seats" do
    cohort.submit

    expect(cohort.update(capacity: nil)).to be(false)
  end
end
