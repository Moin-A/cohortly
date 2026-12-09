# frozen_string_literal: true

require "rails_helper"

# Cloudflare's sessions/new is replayed from spec/fixtures/cloudflare_realtime.
RSpec.describe LiveSessions::Connect, :cloudflare_realtime do
  let(:teacher) { Teacher.create!(email: "teacher@example.com", password: "password123") }
  let(:student) { Student.create!(email: "student@example.com", password: "password123") }
  let(:live_session) { Cohort.create!(teacher:, title: "Rails payments").live_sessions.create!(status: "live") }

  def realtime(name)
    Cloudflare::Realtime::Api::Session.new(configuration: realtime_configuration, client: replaying(name))
  end

  def new_session_id(name) = recording(name).dig("response", "body", "sessionId")

  it "saves the teacher's new Cloudflare session on a Teacher row" do
    participant = described_class.call(live_session, teacher, realtime: realtime("publisher_session_new"))

    expect(participant).to be_a(LiveSessionParticipant::Teacher)
    expect(participant).to have_attributes(cloudflare_session_id: new_session_id("publisher_session_new"),
                                           status: "connecting", user: teacher)
  end

  it "saves a student's on a Student row" do
    participant = described_class.call(live_session, student, realtime: realtime("viewer_session_new"))

    expect(participant).to be_a(LiveSessionParticipant::Student)
    expect(participant.cloudflare_session_id).to eq(new_session_id("viewer_session_new"))
  end

  it "reuses the row on a reconnect" do
    old = LiveSessionParticipant::Student.create!(live_session:, user: student, cloudflare_session_id: "old",
                                                  status: "left", left_at: Time.current)

    participant = described_class.call(live_session, student, realtime: realtime("viewer_session_new"))

    expect(participant.id).to eq(old.id)
    expect(participant).to have_attributes(status: "connecting", left_at: nil)
  end

  it "saves nothing when Cloudflare fails" do
    failing = Cloudflare::Realtime::Api::Session.new(configuration: realtime_configuration,
                                                     client: ->(*) { [ 500, { "errorDescription" => "boom" } ] })

    expect { described_class.call(live_session, student, realtime: failing) }
      .to raise_error(Cloudflare::Realtime::ApiError)
    expect(live_session.participants).to be_empty
  end
end
