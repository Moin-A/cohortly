# frozen_string_literal: true

require "rails_helper"

# Starting a live class, and connecting to it. Cloudflare's sessions/new is
# replayed from spec/fixtures/cloudflare_realtime, never called for real.
RSpec.describe "API live sessions", :cloudflare_realtime, type: :request do
  let(:teacher) { Teacher.create!(email: "teacher@example.com", password: "password123") }
  let(:student) { Student.create!(email: "student@example.com", password: "password123") }
  let(:stranger) { Student.create!(email: "stranger@example.com", password: "password123") }
  let(:cohort) { Cohort.create!(teacher:, title: "Rails payments") }
  let(:json) { response.parsed_body }

  before { cohort.enrollments.create!(student:) }

  def as(user) = { "Authorization" => "Bearer #{AccessToken.encode(user)}" }

  # The Cloudflare client the controller builds, answering with the recorded
  # sessions/new.
  def cloudflare_answers(name)
    api = Cloudflare::Realtime::Api::Session.new(configuration: realtime_configuration, client: replaying(name))
    allow(Cloudflare::Realtime::Api::Session).to receive(:new).and_return(api)
  end

  describe "POST /api/cohorts/:cohort_id/live_sessions" do
    def start(user) = post("/api/cohorts/#{cohort.id}/live_sessions", headers: as(user), as: :json)

    it "lets the cohort's teacher start a class" do
      start(teacher)

      expect(response).to have_http_status(:created)
      expect(json).to include("cohort_id" => cohort.id, "status" => "starting")
    end

    it "refuses a second class while one is starting or live" do
      cohort.live_sessions.create!

      start(teacher)

      expect(response).to have_http_status(:conflict)
    end

    it "refuses a student" do
      start(student)

      expect(response).to have_http_status(:forbidden)
    end

    it "hides the cohort from anyone outside it" do
      start(stranger)

      expect(response).to have_http_status(:not_found)
    end

    it "needs a signed-in user" do
      post "/api/cohorts/#{cohort.id}/live_sessions", as: :json

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "POST /api/live_sessions/:id/participant" do
    let(:live_session) { cohort.live_sessions.create! }
    let(:cloudflare_session_id) { recording("publisher_session_new").dig("response", "body", "sessionId") }

    def connect(user) = post("/api/live_sessions/#{live_session.id}/participant", headers: as(user), as: :json)

    it "connects the teacher to Cloudflare while the class is starting" do
      cloudflare_answers("publisher_session_new")

      connect(teacher)

      expect(response).to have_http_status(:created)
      expect(json).to include("role" => "teacher", "status" => "connecting")
      expect(json).not_to have_key("cloudflare_session_id")
      expect(live_session.reload.teacher.cloudflare_session_id).to eq(cloudflare_session_id)
    end

    it "connects an enrolled student once the class is live" do
      live_session.update!(status: "live")
      cloudflare_answers("viewer_session_new")

      connect(student)

      expect(response).to have_http_status(:created)
      expect(json).to include("role" => "student")
      expect(live_session.students.sole.user).to eq(student)
    end

    it "reuses the participant row on a reconnect, with the new Cloudflare session" do
      cloudflare_answers("publisher_session_new")
      LiveSessionParticipant::Teacher.create!(live_session:, user: teacher, cloudflare_session_id: "old", status: "left")

      connect(teacher)

      expect(live_session.participants.sole).to have_attributes(cloudflare_session_id:, status: "connecting")
    end

    it "keeps students out until the class is live" do
      connect(student)

      expect(response).to have_http_status(:conflict)
    end

    it "keeps everyone out once the class has ended" do
      live_session.update!(status: "ended")

      connect(teacher)

      expect(response).to have_http_status(:conflict)
    end

    it "hides the class from anyone without an active enrollment" do
      live_session.update!(status: "live")
      cohort.enrollments.find_by!(student:).update!(status: "refunded")

      connect(student)

      expect(response).to have_http_status(:not_found)
    end

    it "says live video isn't set up when Cloudflare has no credentials" do
      allow(Cloudflare::Realtime::Api::Session).to receive(:new).and_return(
        Cloudflare::Realtime::Api::Session.new(configuration: Cloudflare::Realtime::Configuration.new(app_id: nil,
                                                                                                  app_token: nil))
      )

      connect(teacher)

      expect(response).to have_http_status(:service_unavailable)
      expect(live_session.participants).to be_empty
    end

    it "reports Cloudflare failures without saving a participant" do
      allow(Cloudflare::Realtime::Api::Session).to receive(:new).and_return(
        Cloudflare::Realtime::Api::Session.new(configuration: realtime_configuration,
                                               client: ->(*) { [ 500, { "errorDescription" => "boom" } ] })
      )

      connect(teacher)

      expect(response).to have_http_status(:bad_gateway)
      expect(live_session.participants).to be_empty
    end
  end
end
