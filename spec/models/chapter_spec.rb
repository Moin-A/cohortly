# frozen_string_literal: true

require "rails_helper"

RSpec.describe Chapter, type: :model do
  let(:teacher) { on_plan(Teacher.create!(email: "teacher@example.com", password: "password123"), "monthly") }
  let(:cohort) { Cohort.create!(teacher:, title: "Product Design") }

  it "goes to the end of its cohort unless given a place" do
    first = cohort.chapters.create!(title: "Basics")
    second = cohort.chapters.create!(title: "Ideation")
    other_cohort = Cohort.create!(teacher:, title: "SaaS")

    expect([ first.position, second.position ]).to eq([ 1, 2 ])
    expect(other_cohort.chapters.create!(title: "Week 1").position).to eq(1)
    expect(cohort.reload.chapters).to eq([ first, second ])
  end

  it "can't share a place with another chapter in the cohort" do
    cohort.chapters.create!(title: "Basics", position: 1)

    expect { cohort.chapters.create!(title: "Ideation", position: 1) }.to raise_error(ActiveRecord::RecordNotUnique)
  end

  it "needs a title within the limit" do
    expect(cohort.chapters.new(title: "")).not_to be_valid
    expect(cohort.chapters.new(title: "a" * (Globals::CHAPTER_TITLE_MAX_LENGTH + 1))).not_to be_valid
  end
end
