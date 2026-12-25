# frozen_string_literal: true

require "rails_helper"

RSpec.describe NotifyTranscriptReadyJob, :fake_video_storage, type: :job do
  include ActiveJob::TestHelper

  let(:webhook_events_enabled) { true }
  let(:media_file) { MediaFile.create!(status: "processing") }
  let(:transcode) do
    t = media_file.start_transcode!("uploads/#{media_file.id}/x.mp4")
    t.update!(status: "ready", duration: 10.0, has_audio: true)
    t
  end

  around do |example|
    settings = Rails.configuration.x.transcript_events
    saved = settings.dup
    settings.enabled = webhook_events_enabled
    example.run
  ensure
    settings.replace(saved)
  end

  def upload_captions
    video_storage.put_hls("#{transcode.output_prefix}#{Video::Captions::DIR}/#{Video::Captions::FILE}", "WEBVTT\n\n")
    video_storage.put_hls("#{transcode.output_prefix}#{Video::Captions::DIR}/#{Video::Playlists::INDEX}",
                          Video::Captions.playlist(transcode.duration))
  end

  context "when transcript events are switched off" do
    let(:webhook_events_enabled) { false }

    it "does nothing" do
      upload_captions
      expect(Video::TranscriptEvents).not_to receive(:publish)

      described_class.perform_now(transcode)

      expect(transcode.reload.transcript_notified_at).to be_nil
    end
  end

  it "does nothing when captions have not been uploaded yet" do
    expect(Video::TranscriptEvents).not_to receive(:publish)

    described_class.perform_now(transcode)

    expect(transcode.reload.transcript_notified_at).to be_nil
  end

  context "with captions uploaded" do
    before { upload_captions }

    it "publishes the transcript-ready event and marks itself acknowledged" do
      published = nil
      allow(Video::TranscriptEvents).to receive(:publish) { |routing_key, body| published = [ routing_key, body ] }

      described_class.perform_now(transcode)

      expect(published.first).to eq(Video::TranscriptEvents::READY_ROUTING_KEY)
      expect(published.second).to include(media_file_id: media_file.id, transcode_id: transcode.id)
      expect(published.second[:captions_url]).to start_with("http")
      expect(transcode.reload.transcript_notified_at).to be_present
    end

    it "says which chapter the class was planned in, if any" do
      published = []
      allow(Video::TranscriptEvents).to receive(:publish) { |_routing_key, body| published << body[:chapter_id] }
      cohort = Cohort.create!(teacher: Teacher.create!(email: "teacher@example.com", password: "password123"), title: "Rails payments")
      chapter = cohort.chapters.create!(title: "Week 1")
      planned = LiveSession.new(cohort:, status: "ended")
      chapter.activities.create!(title: "Kickoff call", activitable: planned)

      [ planned, cohort.live_sessions.create!(status: "ended") ].each do |live_session|
        media_file.update!(live_session:)
        transcode.reload.update!(transcript_notified_at: nil)
        described_class.perform_now(transcode)
      end

      expect(published).to eq([ chapter.id, nil ])
    end

    it "keeps retrying while the broker never confirms, then gives up without acknowledging" do
      attempts = 0
      allow(Video::TranscriptEvents).to receive(:publish) do
        attempts += 1
        raise Video::NotificationError, "no confirm"
      end

      perform_enqueued_jobs(only: described_class) { described_class.perform_later(transcode) }

      expect(attempts).to eq(described_class::RETRY_ATTEMPTS)
      expect(transcode.reload.transcript_notified_at).to be_nil
    end

    it "does not publish again once already acknowledged" do
      transcode.update!(transcript_notified_at: Time.current)
      expect(Video::TranscriptEvents).not_to receive(:publish)

      described_class.perform_now(transcode)
    end
  end
end
