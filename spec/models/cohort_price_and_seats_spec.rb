# frozen_string_literal: true

require "rails_helper"

RSpec.describe Cohort, "price and seats", type: :model do
  let(:teacher) { Teacher.create!(email: "teacher@example.com", password: "password123") }
  let(:cohort) { Cohort.create!(teacher:, title: "Product Design") }

  def enroll(count)
    count.times { |i| cohort.enrollments.create!(student: Student.create!(email: "s#{i}@example.com", password: "password123")) }
  end

  def refused(changes)
    cohort.update(changes)
    cohort.errors.full_messages
  end

  it "starts free, with no seats set" do
    expect(cohort).to have_attributes(price_paise: 0, currency: "INR", capacity: nil)
  end

  describe "price" do
    it "must stay 0 on Free" do
      expect(refused(price_paise: 500_00)).to eq([ "Price needs a paid plan. Upgrade to charge for a cohort." ])
    end

    it "is up to the teacher on a paid plan, within reason" do
      on_plan(teacher, "monthly")

      expect(refused(price_paise: 500_00)).to be_empty
      expect(refused(price_paise: -1)).to eq([ "Price must be greater than or equal to 0" ])
      expect(refused(price_paise: Globals::COHORT_PRICE_MAX_PAISE + 1)).to eq([ "Price can't be more than ₹10,00,000" ])
    end
  end

  describe "seats" do
    it "can't go over the plan's" do
      expect(refused(capacity: 21)).to eq([ "Seats can't be more than 20. Your plan has 20, shared by all your cohorts." ])
      expect(refused(capacity: 20)).to be_empty
    end

    it "must be at least 1" do
      expect(refused(capacity: 0)).to eq([ "Seats must be greater than 0" ])
    end

    it "are shared with the teacher's other cohorts" do
      on_plan(teacher, "monthly")
      Cohort.create!(teacher:, title: "SaaS", capacity: 25)

      expect(cohort.max_capacity).to eq(15)
      expect(refused(capacity: 16)).to eq([ "Seats can't be more than 15. Your plan has 40, shared by all your cohorts." ])
      expect(refused(capacity: 15)).to be_empty
    end

    it "come back when a cohort finishes, and are needed again to reopen it" do
      on_plan(teacher, "monthly")
      finished = Cohort.create!(teacher:, title: "SaaS", capacity: 25, ends_at: 1.day.ago)
      cohort.update!(capacity: 40)

      expect(finished.update(ends_at: 1.week.from_now)).to be(false)
      expect(finished.errors[:capacity]).to be_present
    end

    it "can't be fewer than the students enrolled" do
      enroll(2)

      expect(refused(capacity: 1)).to eq([ "Seats can't be fewer than the 2 students already enrolled" ])
      expect(refused(capacity: 2)).to be_empty
      expect(refused(capacity: nil)).to eq([ "Seats can't be fewer than the 2 students already enrolled" ])
    end

    it "don't block other edits, or fewer seats, once over the plan's limit" do
      on_plan(teacher, "yearly")
      cohort.update!(capacity: 50)
      on_plan(teacher, "monthly")
      cohort.reload

      expect(refused(title: "Renamed")).to be_empty
      expect(refused(capacity: 45)).to be_empty
      expect(refused(capacity: 46)).to be_present
    end
  end
end
