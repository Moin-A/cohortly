# frozen_string_literal: true

require "rails_helper"

RSpec.describe Cohort, type: :model do
  let(:teacher) { on_plan(Teacher.create!(email: "teacher@example.com", password: "password123"), "monthly") }
  let(:now) { Time.zone.parse("2026-12-10 12:00") }

  def cohort(**attributes) = Cohort.new(teacher:, title: "Product Design", **attributes)

  it "needs a title within the limit" do
    expect(cohort(title: "")).not_to be_valid
    expect(cohort(title: "a" * (Globals::COHORT_TITLE_MAX_LENGTH + 1))).not_to be_valid
  end

  it "limits the description" do
    expect(cohort(description: "a" * Globals::COHORT_DESCRIPTION_MAX_LENGTH)).to be_valid
    expect(cohort(description: "a" * (Globals::COHORT_DESCRIPTION_MAX_LENGTH + 1))).not_to be_valid
  end

  it "must end after it starts" do
    invalid = cohort(starts_at: now, ends_at: now - 1.day)

    expect(invalid).not_to be_valid
    expect(invalid.errors[:ends_at]).to eq([ "must be after the start" ])
  end

  describe "upcoming, ongoing and past" do
    let!(:undated) { cohort.tap(&:save!) }
    let!(:upcoming) { cohort(starts_at: now + 1.day, ends_at: now + 1.month).tap(&:save!) }
    let!(:ongoing) { cohort(starts_at: now - 1.day, ends_at: now + 1.month).tap(&:save!) }
    let!(:open_ended) { cohort(starts_at: now - 1.day).tap(&:save!) }
    let!(:past) { cohort(starts_at: now - 1.month, ends_at: now - 1.day).tap(&:save!) }

    it "comes from the dates" do
      expect([ undated, upcoming, ongoing, open_ended, past ].map { it.schedule_status(now) })
        .to eq(%w[upcoming upcoming ongoing ongoing past])
    end

    it "has a matching scope for each" do
      expect(Cohort.upcoming(now)).to contain_exactly(undated, upcoming)
      expect(Cohort.ongoing(now)).to contain_exactly(ongoing, open_ended)
      expect(Cohort.past(now)).to contain_exactly(past)
    end
  end
end
