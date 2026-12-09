# frozen_string_literal: true

require "rails_helper"

RSpec.describe CohortChannel, type: :channel do
  let(:teacher) { Teacher.create!(email: "teacher@example.com", password: "password123") }
  let(:student) { Student.create!(email: "student@example.com", password: "password123") }
  let(:cohort) { Cohort.create!(teacher:, title: "Rails payments") }

  before { cohort.enrollments.create!(student:) }

  def subscribe_as(user, cohort_id: cohort.id)
    stub_connection(current_user: user)
    subscribe(cohort_id:)
  end

  it "lets the cohort's teacher subscribe" do
    subscribe_as(teacher)

    expect(subscription).to be_confirmed
    expect(subscription).to have_stream_for(cohort)
  end

  it "lets an enrolled student subscribe" do
    subscribe_as(student)

    expect(subscription).to have_stream_for(cohort)
  end

  it "rejects a student whose enrollment was refunded" do
    cohort.enrollments.find_by!(student:).update!(status: "refunded")

    subscribe_as(student)

    expect(subscription).to be_rejected
  end

  it "rejects anyone outside the cohort" do
    subscribe_as(Student.create!(email: "stranger@example.com", password: "password123"))

    expect(subscription).to be_rejected
  end

  it "rejects a cohort that doesn't exist" do
    subscribe_as(teacher, cohort_id: 0)

    expect(subscription).to be_rejected
  end

  it "delivers what the server broadcasts to the cohort" do
    expect { described_class.broadcast_to(cohort, { type: "stream_started", live_session_id: 1 }) }
      .to have_broadcasted_to(cohort).from_channel(described_class).with(type: "stream_started", live_session_id: 1)
  end
end
