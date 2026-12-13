# frozen_string_literal: true

require "rails_helper"

RSpec.describe "API cohorts", type: :request do
  let(:teacher) { Teacher.create!(email: "teacher@example.com", password: "password123") }
  let(:other_teacher) { Teacher.create!(email: "other@example.com", password: "password123") }
  let(:student) { Student.create!(email: "student@example.com", password: "password123") }
  let(:json) { response.parsed_body }

  def as(user) = { "Authorization" => "Bearer #{AccessToken.encode(user)}" }

  describe "POST /api/cohorts" do
    let(:attributes) do
      { title: "Design Thinking Workshop", description: "Learn and apply design thinking.",
        starts_at: "2026-12-15T10:00:00Z", ends_at: "2027-01-15T10:00:00Z" }
    end

    def create_cohort(user, cohort = attributes)
      post "/api/cohorts", params: { cohort: }, headers: user ? as(user) : {}, as: :json
    end

    it "lets a teacher create a cohort they teach" do
      create_cohort(teacher)

      expect(response).to have_http_status(:created)
      expect(json).to include("title" => "Design Thinking Workshop", "teacher_id" => teacher.id,
                              "description" => "Learn and apply design thinking.")
      expect(Cohort.find(json["id"]).teacher).to eq(teacher)
    end

    it "says what's wrong with the details" do
      create_cohort(teacher, attributes.merge(title: "", ends_at: "2026-12-01T10:00:00Z"))

      expect(response).to have_http_status(:unprocessable_content)
      expect(json["errors"].keys).to contain_exactly("title", "ends_at")
    end

    it "ignores a teacher_id in the request" do
      create_cohort(teacher, attributes.merge(teacher_id: other_teacher.id))

      expect(Cohort.find(json["id"]).teacher).to eq(teacher)
    end

    it "refuses a student" do
      create_cohort(student)

      expect(response).to have_http_status(:forbidden)
      expect(Cohort.count).to eq(0)
    end

    it "needs a signed-in user" do
      create_cohort(nil)

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "GET /api/cohorts" do
    let!(:taught) { Cohort.create!(teacher:, title: "Product Design") }
    let!(:not_mine) { Cohort.create!(teacher: other_teacher, title: "SaaS") }

    def cohort_ids = json["cohorts"].pluck("id")

    it "lists a teacher's own cohorts" do
      get "/api/cohorts", headers: as(teacher)

      expect(cohort_ids).to eq([ taught.id ])
      expect(json["cohorts"].first).to include("schedule_status" => "upcoming")
    end

    it "lists the cohorts a student is actively enrolled in" do
      taught.enrollments.create!(student:)
      not_mine.enrollments.create!(student:, status: "refunded")

      get "/api/cohorts", headers: as(student)

      expect(cohort_ids).to eq([ taught.id ])
    end
  end
end
