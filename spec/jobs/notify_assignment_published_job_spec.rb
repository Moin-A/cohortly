# frozen_string_literal: true

require "rails_helper"

RSpec.describe NotifyAssignmentPublishedJob, type: :job do
  include ActiveJob::TestHelper

  let(:teacher) { Teacher.create!(email: "teacher@example.com", password: "password123") }
  let(:chapter) { teacher.cohorts.create!(title: "React").chapters.create!(title: "Week 1") }
  let(:assignment) { Assignment.new(instructions: "<h2>Brief</h2><p>Read this</p>") }
  let!(:activity) { chapter.activities.create!(title: "Essay 1", activitable: assignment) }

  let(:events_enabled) { true }

  around do |example|
    settings = Rails.configuration.x.transcript_events
    saved = settings.dup
    settings.enabled = events_enabled
    example.run
  ensure
    settings.replace(saved)
  end

  it "is queued when an assignment is published, not when its draft is saved" do
    expect { assignment.update!(instructions: "<h2>Brief</h2><p>Read this twice</p>") }.not_to have_enqueued_job(described_class)
    expect { assignment.publish }.to have_enqueued_job(described_class).with(assignment).once
    expect { assignment.publish }.not_to have_enqueued_job(described_class) # nothing new to send
  end

  it "sends what students see, not a newer draft" do
    assignment.publish
    assignment.update!(instructions: "<h2>Brief</h2><p>Not yet</p>")

    expect(Video::TranscriptEvents).to receive(:publish).with(
      "assignment.published",
      { activity_id: activity.id, chapter_id: chapter.id, title: "Essay 1", html: "<h2>Brief</h2><p>Read this</p>" }
    )

    described_class.perform_now(assignment)
  end

  it "keeps retrying while the broker never confirms, then gives up" do
    attempts = 0
    allow(Video::TranscriptEvents).to receive(:publish) do
      attempts += 1
      raise Video::NotificationError, "no confirm"
    end

    perform_enqueued_jobs(only: described_class) { assignment.publish }

    expect(attempts).to eq(Globals::ASSIGNMENT_NOTIFY_ATTEMPTS)
  end

  context "when events are switched off" do
    let(:events_enabled) { false }

    it "does nothing" do
      expect(Video::TranscriptEvents).not_to receive(:publish)

      described_class.perform_now(assignment)
    end
  end
end
