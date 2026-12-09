# frozen_string_literal: true

require "rails_helper"

# Cloudflare's side is replayed from spec/fixtures/cloudflare_realtime/.
RSpec.describe LiveSessions::Adapters::Student, :cloudflare_realtime do
  let(:teacher_user) { Teacher.create!(email: "teacher@example.com", password: "password123") }
  let(:student_user) { Student.create!(email: "student@example.com", password: "password123") }
  let(:cohort) { Cohort.create!(teacher: teacher_user, title: "Rails payments") }
  let(:live_session) { cohort.live_sessions.create!(status: "live", started_at: Time.current) }
  let(:answer_sdp) { recording("viewer_renegotiate").dig("request", "body", "sessionDescription", "sdp") }

  # The teacher as the recordings left them: publishing from this session,
  # with the tracks in the order the recorded pull asked for them.
  let!(:teacher) do
    LiveSessionParticipant::Teacher.create!(live_session: live_session, user: teacher_user, status: "connected",
                                            cloudflare_session_id: session_id_in("publisher_tracks_new_local"),
                                            track_names: %w[video audio])
  end

  def enroll(status: "active")
    Enrollment.create!(cohort: cohort, student: student_user, status: status, enrolled_at: Time.current)
  end

  def adapter(client)
    api = Cloudflare::Realtime::Api::Session.new(configuration: realtime_configuration, client: client)
    described_class.new(live_session: live_session, user: student_user, api: api)
  end

  def no_calls = ->(*) { raise "no call expected" }

  it "pulls the teacher's tracks and returns Cloudflare's offer for the browser" do
    enroll
    connection = adapter(replaying_in_order("viewer_session_new", "viewer_tracks_new_remote")).watch

    expect(connection.sdp).to start_with("v=0")
    student = connection.participant.reload
    expect(student).to be_a(LiveSessionParticipant::Student)
    expect(student).to be_connecting
    expect(student.cloudflare_session_id).to eq(session_id_in("viewer_tracks_new_remote"))
  end

  it "connects the student once their browser's answer is passed on" do
    enroll
    adapter(replaying_in_order("viewer_session_new", "viewer_tracks_new_remote")).watch

    connection = adapter(replaying_in_order("viewer_renegotiate")).answer(answer_sdp: answer_sdp)

    expect(connection.participant.reload).to be_connected
    expect(connection.participant.joined_at).to be_present
  end

  it "reuses the student's row when they reconnect" do
    enroll
    2.times { adapter(replaying_in_order("viewer_session_new", "viewer_tracks_new_remote")).watch }

    expect(live_session.students.count).to eq(1)
  end

  it "refuses students without an active enrollment" do
    expect { adapter(no_calls).watch }.to raise_error(LiveSessions::NotAllowed)

    enroll(status: "ended")
    expect { adapter(no_calls).watch }.to raise_error(LiveSessions::NotAllowed)
  end

  it "refuses to pull when the session isn't live or the teacher isn't connected" do
    enroll
    teacher.update!(status: "left")
    expect { adapter(no_calls).watch }.to raise_error(LiveSessions::NotLive)

    teacher.update!(status: "connected")
    live_session.update!(status: "ended")
    expect { adapter(no_calls).watch }.to raise_error(LiveSessions::NotLive)
  end

  it "refuses an answer before watching" do
    enroll

    expect { adapter(no_calls).answer(answer_sdp: answer_sdp) }.to raise_error(LiveSessions::NotLive)
  end

  it "marks the student as left when Cloudflare refuses the pull" do
    enroll
    create = replaying_in_order("viewer_session_new")
    client = ->(method, path, body) { path == "/sessions/new" ? create.call(method, path, body) : [ 404, { "errorDescription" => "Track not found" } ] }

    expect { adapter(client).watch }.to raise_error(Cloudflare::Realtime::ApiError, /Track not found/)
    expect(live_session.students.sole).to be_left
  end
end
