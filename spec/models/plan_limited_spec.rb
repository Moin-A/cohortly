# frozen_string_literal: true

require "rails_helper"

RSpec.describe PlanLimited, type: :model do
  let(:teacher) { Teacher.create!(email: "teacher@example.com", password: "password123") }

  it "lets a Free teacher have only one cohort" do
    Cohort.create!(teacher:, title: "Product Design")
    second = Cohort.create(teacher:, title: "SaaS")

    expect(second.errors[:base]).to eq([ "Your plan allows 1 cohort. Upgrade to add more." ])
  end

  it "lets a Free teacher have only three activities per chapter" do
    cohort = Cohort.create!(teacher:, title: "Product Design")
    week1 = cohort.chapters.create!(title: "Week 1")
    week2 = cohort.chapters.create!(title: "Week 2")
    3.times { |i| week1.activities.create!(title: "Quiz #{i}", activitable: Quiz.new) }

    expect(week1.activities.create(title: "Quiz 4", activitable: Quiz.new).errors[:base])
      .to eq([ "Your plan allows 3 activities per chapter. Upgrade to add more." ])
    expect(week2.activities.create(title: "Quiz", activitable: Quiz.new)).to be_persisted
  end

  it "lets a Free teacher have only three chapters per cohort" do
    cohort = Cohort.create!(teacher:, title: "Product Design")
    3.times { |i| cohort.chapters.create!(title: "Week #{i}") }

    expect(cohort.chapters.create(title: "Week 4").errors[:base])
      .to eq([ "Your plan allows 3 chapters per cohort. Upgrade to add more." ])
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
    teacher.current_subscription.update!(status: "expired")
    cohort = Cohort.create(teacher: teacher.reload, title: "Product Design")

    expect(cohort.errors[:base]).to eq([ "Your plan has ended. Renew to continue." ])
  end
end
