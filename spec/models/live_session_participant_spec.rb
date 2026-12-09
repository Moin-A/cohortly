# frozen_string_literal: true

require "rails_helper"

RSpec.describe LiveSessionParticipant, type: :model do
  def user(name, kind: Student) = kind.create!(email: "#{name}@example.com", password: "password123")

  let(:teacher_user) { user("teacher", kind: Teacher) }
  let(:session) { Cohort.create!(teacher: teacher_user, title: "Rails payments").live_sessions.create! }

  it "stores its kind in the STI type column and defaults to connecting with no tracks" do
    student = LiveSessionParticipant::Student.create!(live_session: session, user: user("student"))

    expect(LiveSessionParticipant.find(student.id)).to be_a(LiveSessionParticipant::Student)
    expect(student.type).to eq("LiveSessionParticipant::Student")
    expect(student).to be_connecting
    expect(student.track_names).to eq([])
  end

  it "gives a user only one row per live session, so a reconnect reuses it" do
    student_user = user("student")
    LiveSessionParticipant::Student.create!(live_session: session, user: student_user)

    duplicate = LiveSessionParticipant::Student.new(live_session: session, user: student_user)
    expect(duplicate).not_to be_valid
    expect { duplicate.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it "allows only one teacher per live session" do
    LiveSessionParticipant::Teacher.create!(live_session: session, user: teacher_user)

    second = LiveSessionParticipant::Teacher.new(live_session: session, user: user("co_teacher", kind: Teacher))
    expect(second).not_to be_valid
    expect { second.save!(validate: false) }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it "allows many students alongside the teacher" do
    LiveSessionParticipant::Teacher.create!(live_session: session, user: teacher_user)
    2.times { |i| LiveSessionParticipant::Student.create!(live_session: session, user: user("student#{i}")) }

    expect(session.students.count).to eq(2)
  end

  it "lets a user reach the live sessions they joined" do
    student_user = user("student")
    LiveSessionParticipant::Student.create!(live_session: session, user: student_user)

    expect(student_user.live_sessions).to eq([ session ])
  end
end
