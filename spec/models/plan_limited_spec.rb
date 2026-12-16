# frozen_string_literal: true

require "rails_helper"

RSpec.describe PlanLimited, type: :model do
  let(:teacher) { Teacher.create!(email: "teacher@example.com", password: "password123") }

  def add_activity(chapter, title)
    chapter.activities.create(title:, activitable: Lesson.new)
  end

  it "lets a Free teacher have only one cohort" do
    Cohort.create!(teacher:, title: "Product Design")
    second = Cohort.create(teacher:, title: "SaaS")

    expect(second.errors[:base]).to eq([ "Your plan allows 1 cohort. Upgrade to add more." ])
  end

  it "lets a Free teacher have only three activities per cohort, across chapters" do
    cohort = Cohort.create!(teacher:, title: "Product Design")
    week1 = cohort.chapters.create!(title: "Week 1")
    week2 = cohort.chapters.create!(title: "Week 2")
    2.times { |i| add_activity(week1, "Lesson #{i}").save! }
    add_activity(week2, "Lesson 3").save!

    expect(add_activity(week2, "Lesson 4").errors[:base])
      .to eq([ "Your plan allows 3 activities per cohort. Upgrade to add more." ])
  end

  it "has no cap on Monthly" do
    on_plan(teacher, "monthly")

    expect { 3.times { |i| Cohort.create!(teacher:, title: "Cohort #{i}") } }.to change(Cohort, :count).by(3)
  end

  it "still lets existing records be updated after a downgrade" do
    on_plan(teacher, "monthly")
    cohorts = Array.new(2) { |i| Cohort.create!(teacher:, title: "Cohort #{i}") }
    on_plan(teacher, "free")

    expect(cohorts.last.update(title: "Renamed")).to be(true)
  end

  it "refuses when the teacher has no live plan" do
    teacher.subscription.update!(status: "expired")
    cohort = Cohort.create(teacher: teacher.reload, title: "Product Design")

    expect(cohort.errors[:base]).to eq([ "Your account has no active plan" ])
  end
end
