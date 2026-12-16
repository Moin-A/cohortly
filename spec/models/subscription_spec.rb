# frozen_string_literal: true

require "rails_helper"

RSpec.describe Subscription, type: :model do
  let(:teacher) { Teacher.create!(email: "teacher@example.com", password: "password123") }

  it "puts every new teacher on Free" do
    expect(teacher.subscription).to have_attributes(plan: Plan.free, status: "active", seat_count: 20,
                                                    max_cohorts: 1, max_activities_per_chapter: 3, max_chapters_per_cohort: 3)
  end

  it "doesn't give students a subscription" do
    student = Student.create!(email: "student@example.com", password: "password123")

    expect(Subscription.where(teacher_id: student.id)).to be_empty
  end

  it "allows only one live subscription per teacher" do
    expect { teacher.subscriptions.create!(plan: Plan.free) }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it "cancels the live subscription when the teacher changes plan" do
    free = teacher.subscription
    monthly = Plan.find_by!(key: "monthly").subscribe!(teacher)

    expect(free.reload.status).to eq("cancelled")
    expect(teacher.reload.subscription).to eq(monthly)
  end

  it "keeps ended subscriptions as history next to the live one" do
    teacher.subscription.update!(status: "expired")
    monthly = Plan.find_by!(key: "monthly").subscribe!(teacher)

    expect(teacher.subscriptions.count).to eq(2)
    expect(teacher.reload.subscription).to eq(monthly)
  end
end
