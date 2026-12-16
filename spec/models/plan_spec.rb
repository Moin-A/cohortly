# frozen_string_literal: true

require "rails_helper"

RSpec.describe Plan, type: :model do
  it "has the launch plans, with null meaning no cap" do
    expect(Plan.order(:id).pluck(:key, :price_paise, :seat_count, :max_cohorts, :max_activities_per_chapter, :max_chapters_per_cohort)).to eq([
      [ "free", 0, 20, 1, 3, 3 ],
      [ "monthly", 2_000_00, 40, nil, nil, nil ],
      [ "yearly", 22_000_00, 50, nil, nil, nil ]
    ])
  end

  it "seeds without overwriting a plan that was edited" do
    Plan.free.update!(seat_count: 25)

    Plan.seed!

    expect(Plan.count).to eq(3)
    expect(Plan.free.seat_count).to eq(25)
  end

  it "copies its limits and price onto a new subscription" do
    teacher = Teacher.create!(email: "teacher@example.com", password: "password123")
    teacher.subscription.update!(status: "cancelled")
    monthly = Plan.find_by!(key: "monthly")

    subscription = monthly.subscribe!(teacher)

    expect(subscription).to have_attributes(plan: monthly, status: "active", seat_count: 40, max_cohorts: nil,
                                            max_activities_per_chapter: nil, max_chapters_per_cohort: nil, price_paise: 2_000_00, currency: "INR")
  end

  it "doesn't change existing subscriptions when the plan changes" do
    teacher = Teacher.create!(email: "teacher@example.com", password: "password123")

    Plan.free.update!(seat_count: 5)

    expect(teacher.subscription.reload.seat_count).to eq(20)
  end
end
