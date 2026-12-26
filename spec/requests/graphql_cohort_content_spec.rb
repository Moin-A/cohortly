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

  describe "an assignment's document" do
    let(:chapter) { cohort.chapters.create!(title: "Week 1") }
    let(:activity) { chapter.activities.create!(title: "Homework", activitable: Assignment.new) }

    def update_assignment(user, instructions, id: activity.id)
      graphql(user, <<~GQL, id:, instructions:)
        mutation($id: ID!, $instructions: String!) {
          updateAssignment(id: $id, instructions: $instructions) { activity { id } errors { field message } }
        }
      GQL
    end

    def read(user)
      result = graphql(user, "query($id: ID!) { activity(id: $id) { title item { ... on Assignment { instructions } } } }", id: activity.id)
      result.dig("data", "activity")
    end

    def publish_assignment(user, id: activity.id)
      graphql(user, "mutation($id: ID!) { publishAssignment(id: $id) { activity { id } errors { field message } } }", id:)
    end

    def document(user) = read(user).dig("item", "instructions")

    def status
      result = graphql(teacher, "query($id: ID!) { activity(id: $id) { item { ... on Assignment { status } } } }", id: activity.id)
      result.dig("data", "activity", "item", "status")
    end

    it "is blank for a new assignment, then what the teacher writes" do
      expect(read(teacher)).to eq("title" => "Homework", "item" => { "instructions" => nil })

      html = '<h2>Brief</h2><p>Read <strong>this</strong> <a href="https://example.com">page</a></p><ol start="2"><li><p>Reply</p></li></ol>'
      expect(update_assignment(teacher, html).dig("data", "updateAssignment", "errors")).to be_empty
      expect(document(teacher)).to eq(html)

      update_assignment(teacher, "")
      expect(document(teacher)).to be_nil
    end

    it "is a draft only the teacher sees, until it's published" do
      cohort.enrollments.create!(student:)
      update_assignment(teacher, "<h2>Brief</h2>")
      expect([ status, document(teacher), document(student) ]).to eq([ "draft", "<h2>Brief</h2>", nil ])

      expect(publish_assignment(teacher).dig("data", "publishAssignment", "errors")).to be_empty
      expect([ status, document(teacher), document(student) ]).to eq([ "published", "<h2>Brief</h2>", "<h2>Brief</h2>" ])
    end

    it "keeps later edits private until it's published again" do
      cohort.enrollments.create!(student:)
      update_assignment(teacher, "<h2>Old</h2>")
      publish_assignment(teacher)

      update_assignment(teacher, "<h2>New</h2>")
      expect([ status, document(teacher), document(student) ]).to eq([ "unpublished changes", "<h2>New</h2>", "<h2>Old</h2>" ])

      publish_assignment(teacher)
      expect([ status, document(student) ]).to eq([ "published", "<h2>New</h2>" ])
    end

    it "keeps the published text when there's no draft to publish" do
      cohort.enrollments.create!(student:)
      update_assignment(teacher, "<h2>Brief</h2>")
      publish_assignment(teacher)

      update_assignment(teacher, "")
      publish_assignment(teacher)
      expect([ status, document(teacher), document(student) ]).to eq([ "published", "<h2>Brief</h2>", "<h2>Brief</h2>" ])
    end

    it "is published only by the cohort's teacher, and only if it's an assignment" do
      cohort.enrollments.create!(student:)
      lesson = chapter.activities.create!(title: "Reading", activitable: Lesson.new)
      update_assignment(teacher, "<h2>Brief</h2>")

      expect(error_code(publish_assignment(student))).to eq("FORBIDDEN")
      expect(error_code(publish_assignment(nil))).to eq("UNAUTHENTICATED")
      expect(error_code(publish_assignment(teacher, id: lesson.id))).to eq("NOT_FOUND")
      expect(document(student)).to be_nil
    end

    it "never stores scripts" do
      update_assignment(teacher, '<p onclick="steal()">Hi<script>steal()</script> <a href="javascript:steal()">there</a><img src="x" onerror="steal()"></p>')

      expect(read(teacher).dig("item", "instructions")).not_to match(/<script|onclick|onerror|javascript:|<img/)
    end

    it "hands back what's wrong" do
      result = update_assignment(teacher, "a" * (Globals::ASSIGNMENT_DOCUMENT_MAX_LENGTH + 1))

      expect(result.dig("data", "updateAssignment", "errors").pluck("field")).to eq([ "instructions" ])
    end

    it "is written only by the cohort's teacher, and only on an assignment" do
      cohort.enrollments.create!(student:)
      lesson = chapter.activities.create!(title: "Reading", activitable: Lesson.new)

      expect(error_code(update_assignment(student, "Mine"))).to eq("FORBIDDEN")
      expect(error_code(update_assignment(nil, "Mine"))).to eq("UNAUTHENTICATED")
      expect(error_code(update_assignment(teacher, "Mine", id: lesson.id))).to eq("NOT_FOUND")
      expect(read(teacher).dig("item", "instructions")).to be_nil
    end

    it "is hidden from people outside the cohort" do
      outsider = Student.create!(email: "outsider@example.com", password: "password123")

      expect([ read(student), read(outsider), read(nil) ]).to eq([ nil, nil, nil ])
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
