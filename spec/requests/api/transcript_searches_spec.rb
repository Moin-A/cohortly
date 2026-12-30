# frozen_string_literal: true

require "rails_helper"

# A member of a cohort asks a question about one of its class recordings. Rails
# checks they may see it, then asks the embeddings service (Embeddings::Client).
RSpec.describe "Searching a class recording's transcript", :fake_embeddings, type: :request do
  let(:teacher) { Teacher.create!(email: "t@example.com", password: "password123") }
  let(:student) { Student.create!(email: "s@example.com", password: "password123") }
  let(:outsider) { Student.create!(email: "o@example.com", password: "password123") }
  let(:cohort) { teacher.cohorts.create!(title: "React", status: "published", capacity: 10).tap { |c| c.enroll(student) } }
  let(:live_session) { cohort.live_sessions.create!(status: "live", started_at: 5.minutes.ago) }
  let(:media_file) { MediaFile.create!(user: teacher, live_session:) }

  def as(user) = { "Authorization" => "Bearer #{AccessToken.encode(user)}" }

  def search(query = "when is the budget due?", user: student, id: media_file.id)
    post "/api/media_files/#{id}/transcript_search", params: { query: }, headers: user ? as(user) : {}, as: :json
  end

  it "returns the answer and sources for an enrolled student" do
    search

    expect(response).to have_http_status(:ok)
    expect(response.parsed_body).to eq(
      "answer" => "The budget is due on Friday.",
      "sources" => [ { "text" => "the budget is due Friday", "start" => 754.2, "end" => 758.9 } ]
    )
    expect(embeddings.searches).to contain_exactly(media_file_id: media_file.id, query: "when is the budget due?", user: student, activity_ids: [])
  end

  it "also looks in the assignments of the chapter the class is in, and no others" do
    week1, week2 = [ "Week 1", "Week 2" ].map { |title| cohort.chapters.create!(title:) }
    week1.activities.create!(title: "Kickoff call", activitable: live_session)
    week1.activities.create!(title: "Reading", activitable: Lesson.new)
    essay = week1.activities.create!(title: "Essay 1", activitable: Assignment.new)
    week2.activities.create!(title: "Essay 2", activitable: Assignment.new)

    search

    expect(embeddings.searches.sole[:activity_ids]).to eq([ essay.id ])
  end

  it "lets the cohort's teacher search" do
    search(user: teacher)

    expect(response).to have_http_status(:ok)
  end

  it "refuses someone signed out" do
    search(user: nil)

    expect(response).to have_http_status(:unauthorized)
    expect(embeddings.searches).to be_empty
  end

  it "hides the recording from someone not in the cohort" do
    search(user: outsider)

    expect(response).to have_http_status(:not_found)
    expect(embeddings.searches).to be_empty
  end

  it "hides a recording that doesn't exist" do
    search(id: 0)

    expect(response).to have_http_status(:not_found)
  end

  it "refuses an empty query" do
    search("   ")

    expect(response).to have_http_status(:unprocessable_content)
    expect(embeddings.searches).to be_empty
  end

  it "refuses a query that is too long" do
    search("a" * (Globals::TRANSCRIPT_SEARCH_QUERY_MAX_LENGTH + 1))

    expect(response).to have_http_status(:unprocessable_content)
    expect(embeddings.searches).to be_empty
  end

  it "says so when the embeddings service is down" do
    embeddings.error = Embeddings::Error

    search

    expect(response).to have_http_status(:bad_gateway)
    expect(response.parsed_body["error"]).to eq(I18n.t("api.errors.transcript_search.unavailable"))
  end
end
