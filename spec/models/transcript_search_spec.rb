# frozen_string_literal: true

require "rails_helper"

RSpec.describe TranscriptSearch do
  let(:teacher) { Teacher.create!(email: "t@example.com", password: "password123") }
  let(:student) { Student.create!(email: "s@example.com", password: "password123") }
  let(:outsider) { Student.create!(email: "o@example.com", password: "password123") }
  let(:cohort) { teacher.cohorts.create!(title: "React", status: "published", capacity: 10).tap { |c| c.enroll(student) } }
  let(:live_session) { cohort.live_sessions.create!(status: "live", started_at: 5.minutes.ago) }
  let(:recording) { MediaFile.create!(user: teacher, live_session:) }

  def search(user: student, media_file: recording, query: "budget") = described_class.new(user:, media_file:, query:)

  describe "#visible?" do
    it "lets the cohort's teacher and enrolled students see its recordings" do
      expect(search(user: teacher)).to be_visible
      expect(search(user: student)).to be_visible
    end

    it "hides them from everyone else" do
      expect(search(user: outsider)).not_to be_visible
      expect(search(user: nil)).not_to be_visible
    end

    it "hides a file that isn't a class recording, or doesn't exist" do
      expect(search(media_file: MediaFile.create!(user: student))).not_to be_visible
      expect(search(media_file: nil)).not_to be_visible
    end
  end

  describe "validation" do
    it "needs a question of a sensible length" do
      expect(search(query: "")).not_to be_valid
      expect(search(query: "a" * (Globals::TRANSCRIPT_SEARCH_QUERY_MAX_LENGTH + 1))).not_to be_valid
      expect(search(query: "a" * Globals::TRANSCRIPT_SEARCH_QUERY_MAX_LENGTH)).to be_valid
    end
  end
end
