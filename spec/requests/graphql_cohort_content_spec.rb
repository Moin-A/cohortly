# frozen_string_literal: true

require "rails_helper"

RSpec.describe "GraphQL chapters and activities", type: :request do
  let(:teacher) { on_plan(Teacher.create!(email: "teacher@example.com", password: "password123"), "monthly") }
  let(:student) { Student.create!(email: "student@example.com", password: "password123") }
  let(:cohort) { Cohort.create!(teacher:, title: "Product Design") }

  def graphql(user, query, **variables)
    headers = user ? { "Authorization" => "Bearer #{AccessToken.encode(user)}" } : {}
    post "/graphql", params: { query:, variables: }, headers:, as: :json
    response.parsed_body
  end

  def create_chapter(user, title, cohort_id: cohort.id)
    graphql(user, <<~GQL, cohortId: cohort_id, title:)
      mutation($cohortId: ID!, $title: String!) {
        createChapter(cohortId: $cohortId, title: $title) { chapter { id title position } errors { field message } }
      }
    GQL
  end

  def create_activity(user, chapter, title, kind)
    graphql(user, <<~GQL, chapterId: chapter.id, title:, kind:)
      mutation($chapterId: ID!, $title: String!, $kind: ActivityKind!) {
        createActivity(chapterId: $chapterId, title: $title, kind: $kind) {
          activity { title position item { __typename } }
          errors { field message }
        }
      }
    GQL
  end

  def error_code(result) = result.dig("errors", 0, "extensions", "code")

  describe "createChapter" do
    it "adds chapters at the end of the cohort" do
      create_chapter(teacher, " Week 1 ")
      result = create_chapter(teacher, "Week 2")

      expect(result.dig("data", "createChapter", "chapter")).to include("title" => "Week 2", "position" => 2)
      expect(cohort.chapters.pluck(:title)).to eq([ "Week 1", "Week 2" ])
    end

    it "hands back what's wrong" do
      result = create_chapter(teacher, " ")

      expect(result.dig("data", "createChapter", "errors").pluck("field")).to eq([ "title" ])
      expect(cohort.chapters).to be_empty
    end

    it "lets only the cohort's teacher add one" do
      cohort.enrollments.create!(student:)

      expect(error_code(create_chapter(student, "Week 1"))).to eq("FORBIDDEN")
      expect(error_code(create_chapter(Teacher.create!(email: "other@example.com", password: "password123"), "Week 1")))
        .to eq("NOT_FOUND")
      expect(error_code(create_chapter(teacher, "Week 1", cohort_id: 0))).to eq("NOT_FOUND")
      expect(cohort.chapters).to be_empty
    end
  end

  describe "createActivity" do
    let(:chapter) { cohort.chapters.create!(title: "Week 1") }

    it "adds each kind at the end of the chapter; a live session is planned for the chapter's cohort" do
      %w[LIVE_SESSION LESSON ASSIGNMENT QUIZ].each_with_index do |kind, index|
        result = create_activity(teacher, chapter, "Activity #{index + 1}", kind)
        expect(result.dig("data", "createActivity", "activity", "position")).to eq(index + 1)
      end

      expect(chapter.activities.map(&:activitable_type)).to eq(%w[LiveSession Lesson Assignment Quiz])
      expect(chapter.activities.first.live_session).to have_attributes(cohort_id: cohort.id, status: "scheduled")
    end

    it "hands back what's wrong" do
      result = create_activity(teacher, chapter, "", "LESSON")

      expect(result.dig("data", "createActivity", "errors").pluck("field")).to eq([ "title" ])
      expect(Lesson.count).to eq(0)
    end

    it "lets only the cohort's teacher add one" do
      cohort.enrollments.create!(student:)

      expect(error_code(create_activity(student, chapter, "Quiz", "QUIZ"))).to eq("FORBIDDEN")
      expect(error_code(create_activity(nil, chapter, "Quiz", "QUIZ"))).to eq("UNAUTHENTICATED")
      expect(chapter.activities).to be_empty
    end
  end

  describe "updateActivity" do
    let(:chapter) { cohort.chapters.create!(title: "Week 1") }
    let!(:activity) { chapter.activities.create!(title: "Kickoff", activitable: LiveSession.new(cohort:, status: "scheduled")) }

    def update_activity(user, title, id: activity.id)
      graphql(user, <<~GQL, id:, title:)
        mutation($id: ID!, $title: String!) {
          updateActivity(id: $id, title: $title) {
            activity { id title item { __typename } }
            errors { field message }
          }
        }
      GQL
    end

    it "renames an activity, which stays the same kind and in the same place" do
      chapter.activities.create!(title: "Homework", activitable: Assignment.new)
      result = update_activity(teacher, " Kickoff call ")

      expect(result.dig("data", "updateActivity")).to eq(
        "activity" => { "id" => activity.id.to_s, "title" => "Kickoff call", "item" => { "__typename" => "LiveSession" } }, "errors" => []
      )
      expect(chapter.activities.order(:position).pluck(:title)).to eq([ "Kickoff call", "Homework" ])
    end

    it "hands back what's wrong" do
      result = update_activity(teacher, " ")

      expect(result.dig("data", "updateActivity", "activity")).to be_nil
      expect(result.dig("data", "updateActivity", "errors").pluck("field")).to eq([ "title" ])
      expect(activity.reload.title).to eq("Kickoff")
    end

    it "lets only the cohort's teacher rename one" do
      cohort.enrollments.create!(student:)

      expect(error_code(update_activity(student, "Mine"))).to eq("FORBIDDEN")
      expect(error_code(update_activity(nil, "Mine"))).to eq("UNAUTHENTICATED")
      expect(error_code(update_activity(teacher, "Mine", id: 0))).to eq("NOT_FOUND")
      expect(activity.reload.title).to eq("Kickoff")
    end
  end

  describe "deleteChapter and deleteActivity" do
    let(:chapter) { cohort.chapters.create!(title: "Week 1") }
    let!(:activity) { chapter.activities.create!(title: "Reading", activitable: Lesson.new) }

    def delete(user, mutation, id)
      graphql(user, "mutation($id: ID!) { #{mutation}(id: $id) { id } }", id:)
    end

    it "removes an activity with its item, and a chapter with its activities" do
      expect(delete(teacher, "deleteActivity", activity.id).dig("data", "deleteActivity", "id")).to eq(activity.id.to_s)
      expect(Lesson.count).to eq(0)

      chapter.activities.create!(title: "Quiz", activitable: Quiz.new)
      delete(teacher, "deleteChapter", chapter.id)
      expect([ Chapter.count, Activity.count, Quiz.count ]).to eq([ 0, 0, 0 ])
    end

    it "lets only the cohort's teacher remove them" do
      cohort.enrollments.create!(student:)

      expect(error_code(delete(student, "deleteActivity", activity.id))).to eq("FORBIDDEN")
      expect(error_code(delete(student, "deleteChapter", chapter.id))).to eq("FORBIDDEN")
      expect(error_code(delete(teacher, "deleteChapter", 0))).to eq("NOT_FOUND")
      expect([ Chapter.count, Activity.count ]).to eq([ 1, 1 ])
    end
  end
end
