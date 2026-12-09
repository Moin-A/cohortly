# frozen_string_literal: true

require "rails_helper"

RSpec.describe LiveSession, type: :model do
  let(:teacher_user) { User.create!(email: "teacher@example.com", password: "password123", confirmed_at: Time.current) }
  let(:cohort) { Cohort.create!(account: Account.create!(user: teacher_user), title: "Rails payments") }

  it "starts in the starting status" do
    expect(cohort.live_sessions.create!).to be_starting
  end

  it "allows only one starting or live session per cohort" do
    cohort.live_sessions.create!(status: "live")

    expect { cohort.live_sessions.create!(status: "starting") }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it "allows a new session once the previous one has ended" do
    cohort.live_sessions.create!(status: "ended")

    expect(cohort.live_sessions.create!(status: "live")).to be_persisted
    expect(cohort.live_sessions.active.count).to eq(1)
  end

  it "separates its teacher from its students" do
    session = cohort.live_sessions.create!
    teacher = session.participants.create!(type: "LiveSessionParticipant::Teacher", user: teacher_user,
                                           track_names: %w[video audio])
    student_user = User.create!(email: "student@example.com", password: "password123", confirmed_at: Time.current)
    student = LiveSessionParticipant::Student.create!(live_session: session, user: student_user)

    session.reload
    expect(session.teacher).to eq(teacher)
    expect(session.teacher.track_names).to eq(%w[video audio])
    expect(session.students).to eq([ student ])
    expect(session.participants).to contain_exactly(teacher, student)
  end
end
