# frozen_string_literal: true

require "rails_helper"

RSpec.describe LiveSession, type: :model do
  let(:teacher_user) { Teacher.create!(email: "teacher@example.com", password: "password123") }
  let(:cohort) { Cohort.create!(teacher: teacher_user, title: "Rails payments") }

  it "starts in the starting status" do
    expect(cohort.live_sessions.create!).to be_starting
  end

  it "can be planned ahead without blocking a live class" do
    planned = cohort.live_sessions.create!(status: "scheduled", scheduled_start_at: 1.day.from_now,
                                           scheduled_end_at: 1.day.from_now + 90.minutes)

    expect(planned).to be_scheduled
    expect(cohort.live_sessions.active).to be_empty
    expect(cohort.live_sessions.create!(status: "live")).to be_persisted
  end

  it "must end a planned class after it starts" do
    planned = cohort.live_sessions.new(status: "scheduled", scheduled_start_at: 1.day.from_now,
                                       scheduled_end_at: 1.day.from_now - 1.hour)

    expect(planned).not_to be_valid
    expect(planned.errors[:scheduled_end_at]).to eq([ "must be after the start" ])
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
    student_user = Student.create!(email: "student@example.com", password: "password123")
    student = LiveSessionParticipant::Student.create!(live_session: session, user: student_user)

    session.reload
    expect(session.teacher).to eq(teacher)
    expect(session.teacher.track_names).to eq(%w[video audio])
    expect(session.students).to eq([ student ])
    expect(session.participants).to contain_exactly(teacher, student)
  end

  it "asks its cohort who teaches it and who may join" do
    session = cohort.live_sessions.create!
    student_user = Student.create!(email: "student@example.com", password: "password123")
    cohort.enrollments.create!(student: student_user)
    stranger = Student.create!(email: "stranger@example.com", password: "password123")

    expect(session.taught_by?(teacher_user)).to be(true)
    expect(session.taught_by?(student_user)).to be(false)
    expect([ teacher_user, student_user, stranger ].map { |user| session.member?(user) }).to eq([ true, true, false ])
  end

  it "is open to its teacher from starting until it ends, and to students only while live" do
    session = cohort.live_sessions.create!
    student_user = Student.create!(email: "student@example.com", password: "password123")

    opens = LiveSession::STATUSES.to_h do |status|
      session.update!(status:)
      [ status, [ session.open_to?(teacher_user), session.open_to?(student_user) ] ]
    end

    expect(opens).to eq("scheduled" => [ false, false ], "starting" => [ true, false ],
                        "live" => [ true, true ], "ended" => [ false, false ])
  end

  it "gives its teacher a Teacher participant and everyone else a Student one" do
    session = cohort.live_sessions.create!
    student_user = Student.create!(email: "student@example.com", password: "password123")

    expect(session.participant_class_for(teacher_user)).to eq(LiveSessionParticipant::Teacher)
    expect(session.participant_class_for(student_user)).to eq(LiveSessionParticipant::Student)
  end
end
