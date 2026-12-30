# frozen_string_literal: true

require "rails_helper"

RSpec.describe "GraphQL cohort", type: :request do
  let(:teacher) { on_plan(Teacher.create!(email: "teacher@example.com", password: "password123"), "monthly") }
  let(:student) { Student.create!(email: "student@example.com", password: "password123") }
  let(:cohort) { Cohort.create!(teacher:, title: "Product Design", description: "From idea to prototype.") }
  let(:json) { response.parsed_body }

  let(:cohort_query) do
    <<~GQL
      query($id: ID!) {
        cohort(id: $id) {
          title description imageUrl
          chapters {
            title position
            activities {
              title position
              item {
                __typename
                ... on Lesson { durationMinutes }
                ... on Quiz { opensAt }
                ... on Assignment { dueAt }
                ... on LiveSession { status scheduledStartAt }
              }
            }
          }
        }
      }
    GQL
  end

  def fetch_cohort(user, id = cohort.id)
    headers = user ? { "Authorization" => "Bearer #{AccessToken.encode(user)}" } : {}
    post "/graphql", params: { query: cohort_query, variables: { id: } }, headers:, as: :json
  end

  def add_activity(chapter, title, position, item)
    chapter.activities.create!(title:, position:, activitable: item)
  end

  before do
    basics = cohort.chapters.create!(title: "Basics", position: 2)
    intro = cohort.chapters.create!(title: "Intro", position: 1)
    add_activity(basics, "Kickoff call", 2, LiveSession.new(cohort:, status: "ended"))
    add_activity(basics, "Reading", 1, Lesson.new(duration_minutes: 20))
    add_activity(intro, "Check-in", 1, Quiz.new(opens_at: Time.utc(2026, 12, 20)))
    add_activity(intro, "Persona", 2, Assignment.new(due_at: Time.utc(2026, 12, 22)))
  end

  it "returns the whole tree, in order, with each item's own fields" do
    fetch_cohort(teacher)

    expect(json["errors"]).to be_nil
    expect(json.dig("data", "cohort")).to eq(
      "title" => "Product Design", "description" => "From idea to prototype.", "imageUrl" => nil,
      "chapters" => [
        { "title" => "Intro", "position" => 1, "activities" => [
          { "title" => "Check-in", "position" => 1, "item" => { "__typename" => "Quiz", "opensAt" => "2026-12-20T00:00:00Z" } },
          { "title" => "Persona", "position" => 2, "item" => { "__typename" => "Assignment", "dueAt" => "2026-12-22T00:00:00Z" } }
        ] },
        { "title" => "Basics", "position" => 2, "activities" => [
          { "title" => "Reading", "position" => 1, "item" => { "__typename" => "Lesson", "durationMinutes" => 20 } },
          { "title" => "Kickoff call", "position" => 2,
            "item" => { "__typename" => "LiveSession", "status" => "ended", "scheduledStartAt" => nil } }
        ] }
      ]
    )
  end

  it "gives every class with its recordings, oldest first, to the students too" do
    cohort.enrollments.create!(student:)
    unrecorded = cohort.live_sessions.sole
    recorded = cohort.live_sessions.create!(status: "ended")
    recordings = Array.new(2) { recorded.recordings.create!(status: "ready") }

    post "/graphql", params: { query: "query($id: ID!) { cohort(id: $id) { liveSessions { id recordings { id } } } }", variables: { id: cohort.id } },
                     headers: { "Authorization" => "Bearer #{AccessToken.encode(student)}" }, as: :json

    expect(json["errors"]).to be_nil
    expect(json.dig("data", "cohort", "liveSessions")).to eq([
      { "id" => unrecorded.id.to_s, "recordings" => [] },
      { "id" => recorded.id.to_s, "recordings" => recordings.map { { "id" => it.id.to_s } } }
    ])
  end

  it "says which recordings can be watched yet" do
    recorded = cohort.live_sessions.create!(status: "ended")
    recorded.recordings.create!(status: "ready", hls_key: "media/1/hls/1/master.m3u8")
    recorded.recordings.create!(status: "processing")

    post "/graphql", params: { query: "query($id: ID!) { cohort(id: $id) { liveSessions { recordings { ready } } } }", variables: { id: cohort.id } },
                     headers: { "Authorization" => "Bearer #{AccessToken.encode(teacher)}" }, as: :json

    expect(json["errors"]).to be_nil
    expect(json.dig("data", "cohort", "liveSessions").last["recordings"].pluck("ready")).to eq([ true, false ])
  end

  it "gives the image as a URL on this app" do
    cohort.image.attach(io: StringIO.new(file_fixture_webp), filename: "cover.webp", content_type: "image/webp")

    fetch_cohort(teacher)

    expect(json.dig("data", "cohort", "imageUrl")).to start_with("http://www.example.com/rails/active_storage/blobs/redirect/")
  end

  it "loads the tree in a fixed number of queries, however many activities there are" do
    count = -> { queries_during { fetch_cohort(teacher) } }
    before = count.call
    add_activity(cohort.chapters.first, "Extra", 3, Lesson.new)

    expect(count.call).to eq(before)
  end

  it "is visible to an actively enrolled student" do
    cohort.enrollments.create!(student:)

    fetch_cohort(student)

    expect(json.dig("data", "cohort", "title")).to eq("Product Design")
  end

  it "is null for anyone outside the cohort, or a cohort that doesn't exist" do
    cohort.enrollments.create!(student:, status: "refunded")

    [ student, Teacher.create!(email: "other@example.com", password: "password123"), nil ].each do |user|
      fetch_cohort(user)
      expect(json.dig("data", "cohort")).to be_nil
    end

    fetch_cohort(teacher, 0)
    expect(json.dig("data", "cohort")).to be_nil
  end

  describe "cohorts" do
    def list(user)
      headers = user ? { "Authorization" => "Bearer #{AccessToken.encode(user)}" } : {}
      post "/graphql", params: { query: "{ cohorts { title scheduleStatus studentCount updatedAt } }" }, headers:, as: :json
      response.parsed_body.dig("data", "cohorts")
    end

    it "lists a teacher's own cohorts, most recently updated first, with their active students" do
      other = Cohort.create!(teacher:, title: "Web Development")
      Cohort.create!(teacher: Teacher.create!(email: "other@example.com", password: "password123"), title: "Not mine")
      cohort.enrollments.create!(student:)
      cohort.enrollments.create!(student: Student.create!(email: "gone@example.com", password: "password123"), status: "refunded")
      other.touch(time: 1.day.from_now)

      expect(list(teacher).map { it.slice("title", "studentCount") })
        .to eq([ { "title" => "Web Development", "studentCount" => 0 }, { "title" => "Product Design", "studentCount" => 1 } ])
    end

    it "lists only the cohorts a student is actively enrolled in, and nothing when signed out" do
      cohort.enrollments.create!(student:)
      Cohort.create!(teacher:, title: "Refunded").enrollments.create!(student:, status: "refunded")

      expect(list(student).pluck("title")).to eq([ "Product Design" ])
      expect(list(nil)).to eq([])
    end
  end

  # A 1x1 WebP.
  def file_fixture_webp = Base64.decode64("UklGRhoAAABXRUJQVlA4TA0AAAAvAAAAEAcQERGIiP4HAA==")

  def queries_during(&)
    queries = 0
    counter = ->(*, payload) { queries += 1 unless payload[:name].in?(%w[SCHEMA TRANSACTION]) }
    ActiveSupport::Notifications.subscribed(counter, "sql.active_record", &)
    queries
  end
end
