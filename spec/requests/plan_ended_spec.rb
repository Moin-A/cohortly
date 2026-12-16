# frozen_string_literal: true

require "rails_helper"

# A teacher whose plan was cancelled or expired: their cohorts are locked,
# but the students keep their access.
RSpec.describe "A teacher whose plan has ended", type: :request do
  let(:teacher) { Teacher.create!(email: "teacher@example.com", password: "password123") }
  let(:student) { Student.create!(email: "student@example.com", password: "password123") }
  let(:cohort) { Cohort.create!(teacher:, title: "Product Design") }
  let(:chapter) { cohort.chapters.create!(title: "Week 1") }
  let!(:activity) { chapter.activities.create!(title: "Reading", activitable: Lesson.new) }
  let(:message) { "Your plan has ended. Renew to continue." }

  before do
    cohort.enrollments.create!(student:)
    teacher.current_subscription.update!(status: "expired")
  end

  def as(user) = { "Authorization" => "Bearer #{AccessToken.encode(user)}" }

  def graphql(query, user: teacher)
    post "/graphql", params: { query: }, headers: as(user), as: :json
    response.parsed_body
  end

  {
    "edit the cohort" => -> { %(updateCohort(id: "#{cohort.id}", title: "New") { cohort { id } }) },
    "add a chapter" => -> { %(createChapter(cohortId: "#{cohort.id}", title: "Week 2") { chapter { id } }) },
    "remove a chapter" => -> { %(deleteChapter(id: "#{chapter.id}") { id }) },
    "add an activity" => -> { %(createActivity(chapterId: "#{chapter.id}", title: "Quiz", kind: QUIZ) { activity { id } }) },
    "remove an activity" => -> { %(deleteActivity(id: "#{activity.id}") { id }) }
  }.each do |change, mutation|
    it "can't #{change}" do
      error = graphql("mutation { #{instance_exec(&mutation)} }")["errors"].first

      expect(error).to include("message" => message, "extensions" => include("code" => "PLAN_ENDED"))
      expect(cohort.reload.title).to eq("Product Design")
      expect([ Chapter.count, Activity.count ]).to eq([ 1, 1 ])
    end
  end

  it "can't create a cohort" do
    json = graphql('mutation { createCohort(title: "SaaS") { cohort { id } errors { message } } }')

    expect(json.dig("data", "createCohort")).to eq("cohort" => nil, "errors" => [ { "message" => message } ])
  end

  it "can't start a live class, even with one scheduled" do
    cohort.live_sessions.create!(status: "scheduled")

    post "/api/cohorts/#{cohort.id}/live_sessions", headers: as(teacher), as: :json

    expect(response).to have_http_status(:forbidden)
    expect(response.parsed_body["error"]).to eq(message)
    expect(cohort.live_sessions.active).to be_empty
  end

  it "can't change the cohort's image" do
    delete "/api/cohorts/#{cohort.id}/image", headers: as(teacher)
    expect(response).to have_http_status(:forbidden)

    put "/api/cohorts/#{cohort.id}/image", headers: as(teacher)
    expect(response.parsed_body["error"]).to eq(message)
  end

  it "can still see the cohort, but not edit it" do
    json = graphql(%({ cohort(id: "#{cohort.id}") { title canEdit } }))

    expect(json.dig("data", "cohort")).to eq("title" => "Product Design", "canEdit" => false)
  end

  it "doesn't lock the students out" do
    json = graphql(%({ cohort(id: "#{cohort.id}") { chapters { title activities { title } } } }), user: student)

    expect(json.dig("data", "cohort", "chapters")).to eq([ { "title" => "Week 1", "activities" => [ { "title" => "Reading" } ] } ])
  end

  it "can change things again after renewing" do
    on_plan(teacher, "monthly")

    json = graphql(%(mutation { createChapter(cohortId: "#{cohort.id}", title: "Week 2") { chapter { title } } }))

    expect(json.dig("data", "createChapter", "chapter", "title")).to eq("Week 2")
  end

  it "keeps everything working while a payment is past due" do
    teacher.subscriptions.last.update!(status: "past_due")

    json = graphql(%(mutation { createChapter(cohortId: "#{cohort.id}", title: "Week 2") { chapter { title } } }))

    expect(json["errors"]).to be_nil
  end
end
