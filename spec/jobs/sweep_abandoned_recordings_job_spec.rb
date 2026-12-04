# frozen_string_literal: true

require "rails_helper"

RSpec.describe SweepAbandonedRecordingsJob, :fake_video_storage do
  def recording(last_activity:)
    MediaFile.start_recording!(user: nil, content_type: "video/webm").tap do |media_file|
      media_file.update_columns(updated_at: last_activity)
    end
  end

  it "discards recordings that stopped sending parts" do
    stale = recording(last_activity: (described_class::ABANDON_AFTER + 1.minute).ago)

    described_class.perform_now

    expect(MediaFile.exists?(stale.id)).to be(false)
    expect(video_storage.open_upload?(stale.upload_id)).to be(false)
  end

  it "leaves recordings that are still sending parts" do
    live = recording(last_activity: (described_class::ABANDON_AFTER - 1.minute).ago)

    described_class.perform_now

    expect(MediaFile.exists?(live.id)).to be(true)
    expect(video_storage.open_upload?(live.upload_id)).to be(true)
  end

  it "leaves finished videos alone" do
    finished = MediaFile.create!(status: "ready")
    finished.update_columns(updated_at: 1.year.ago)

    described_class.perform_now

    expect(MediaFile.exists?(finished.id)).to be(true)
  end
end
