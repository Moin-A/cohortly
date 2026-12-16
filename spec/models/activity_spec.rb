# frozen_string_literal: true

require "rails_helper"

RSpec.describe Activity, type: :model do
  let(:teacher) { on_plan(Teacher.create!(email: "teacher@example.com", password: "password123"), "monthly") }
  let(:cohort) { Cohort.create!(teacher:, title: "Product Design") }
  let(:chapter) { cohort.chapters.create!(title: "Design Thinking Basics") }

  def scheduled_class(cohort = self.cohort) = cohort.live_sessions.create!(status: "scheduled")

  it "holds each kind in order, with its own details" do
    kickoff = chapter.activities.create!(title: "Kickoff", activitable: scheduled_class)
    reading = chapter.activities.create!(title: "Basics", activitable: Lesson.new(duration_minutes: 20))
    research = chapter.activities.create!(title: "User research", activitable: Assignment.new(due_at: 2.days.from_now))
    test = chapter.activities.create!(title: "Module 1", activitable: Quiz.new(duration_minutes: 60))

    expect(chapter.activities.reload).to eq([ kickoff, reading, research, test ])
    expect(chapter.activities.map(&:position)).to eq([ 1, 2, 3, 4 ])
    expect([ kickoff.live_session?, reading.lesson?, research.assignment?, test.quiz? ]).to all(be(true))
    expect(reading.lesson.duration_minutes).to eq(20)
    expect(cohort.activities).to contain_exactly(kickoff, reading, research, test)
  end

  it "gives each kind its activity back" do
    live_session = scheduled_class
    chapter.activities.create!(title: "Kickoff", activitable: live_session)

    expect(live_session.reload.activity.title).to eq("Kickoff")
    expect(live_session.activity.cohort).to eq(cohort)
  end

  it "destroys its live session, lesson, assignment or quiz with it" do
    chapter.activities.create!(title: "Kickoff", activitable: scheduled_class)
    chapter.activities.create!(title: "Basics", activitable: Lesson.new)

    expect { cohort.destroy! }.to change(Activity, :count).by(-2)
      .and change(Lesson, :count).by(-1)
      .and change(LiveSession, :count).by(-1)
      .and change(Chapter, :count).by(-1)
  end

  it "only takes a live session from the chapter's own cohort" do
    other_cohort = Cohort.create!(teacher:, title: "SaaS")
    activity = chapter.activities.new(title: "Kickoff", activitable: scheduled_class(other_cohort))

    expect(activity).not_to be_valid
    expect(activity.errors[:activitable]).to eq([ "must belong to the same cohort as the chapter" ])
  end

  it "needs a title and a kind" do
    expect(chapter.activities.new(title: "", activitable: Lesson.new)).not_to be_valid
    expect(chapter.activities.new(title: "Basics")).not_to be_valid
  end
end
