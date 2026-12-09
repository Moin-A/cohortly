# frozen_string_literal: true

require "rails_helper"

# Cloudflare's side is replayed from spec/fixtures/cloudflare_realtime/.
RSpec.describe LiveSessions::Adapters::Teacher, :cloudflare_realtime do
  let(:teacher_user) { Teacher.create!(email: "teacher@example.com", password: "password123") }
  let(:cohort) { Cohort.create!(teacher: teacher_user, title: "Rails payments") }
  let(:offer_sdp) { recording("publisher_tracks_new_local").dig("request", "body", "sessionDescription", "sdp") }
  let(:tracks) { [ { mid: "0", track_name: "audio" }, { mid: "1", track_name: "video" } ] }

  def api(client) = Cloudflare::Realtime::Api::Session.new(configuration: realtime_configuration, client: client)

  def go_live(client, user: teacher_user)
    described_class.go_live(cohort: cohort, user: user, offer_sdp: offer_sdp, tracks: tracks, api: api(client))
  end

  it "creates the live session, pushes the teacher's tracks and returns Cloudflare's answer" do
    connection = go_live(replaying_in_order("publisher_session_new", "publisher_tracks_new_local"))

    expect(connection.sdp).to start_with("v=0")
    teacher = connection.participant.reload
    expect(teacher).to be_a(LiveSessionParticipant::Teacher)
    expect(teacher).to be_connected
    expect(teacher.cloudflare_session_id).to eq(session_id_in("publisher_tracks_new_local"))
    expect(teacher.track_names).to eq(%w[audio video])
    expect(teacher.joined_at).to be_present
    expect(teacher.live_session).to be_live
    expect(teacher.live_session.started_at).to be_present
  end

  it "lets only the cohort's teacher go live" do
    other = Teacher.create!(email: "other@example.com", password: "password123")

    expect { go_live(->(*) { raise "no call expected" }, user: other) }.to raise_error(LiveSessions::NotAllowed)
    expect(LiveSession.count).to eq(0)
  end

  it "refuses a second session while one is active" do
    cohort.live_sessions.create!(status: "live")

    expect { go_live(->(*) { raise "no call expected" }) }.to raise_error(LiveSessions::AlreadyLive)
  end

  it "ends the session when Cloudflare refuses the tracks, without announcing it" do
    failing = replaying_in_order("publisher_session_new")
    client = lambda do |method, path, body|
      path == "/sessions/new" ? failing.call(method, path, body) : [ 500, { "errorDescription" => "boom" } ]
    end

    expect { go_live(client) }.to raise_error(Cloudflare::Realtime::ApiError, /boom/)
    live_session = cohort.live_sessions.sole
    expect(live_session).to be_ended
    expect(live_session.teacher).to be_left
  end
end
