# frozen_string_literal: true

require "rails_helper"

RSpec.describe AssembleTranscodeJob, :video_storage, type: :job do
  include ActiveJob::TestHelper

  before do
    allow(Video::EncoderSelector).to receive(:call).and_return("libx264")
    allow(Transcode).to receive(:slice_seconds).and_return(Video::SEGMENT_SECONDS * 2)
  end

  # Runs plan + every piece, which leaves the transcode assembling with
  # AssembleTranscodeJob enqueued (not yet performed).
  def encoded(clip = :long)
    media_file = MediaFile.create!(status: "processing")
    key = "uploads/#{media_file.id}/#{SecureRandom.uuid}/#{VideoClips::FILES.fetch(clip)}"
    video_storage.upload_file(key, VideoClips.path(clip), content_type: "video/mp4")
    transcode = media_file.start_transcode!(key)
    PlanTranscodeJob.perform_now(transcode)
    transcode.reload.chunks.each { |chunk| chunk.job_class.perform_now(chunk) }
    transcode.reload
  end

  it "writes playlists, verifies, marks ready and tags the original" do
    transcode = encoded
    expect(transcode).to be_assembling

    described_class.perform_now(transcode)

    media_file = transcode.media_file.reload
    expect(transcode.reload).to be_ready
    expect(media_file).to have_attributes(status: "ready", hls_key: transcode.master_key)
    expect(video_storage.read(transcode.master_key)).to include("#EXT-X-STREAM-INF", Video::Playlists::AUDIO_GROUP)
    expect(video_storage.tags(transcode.source_key)).to eq(Video::Storage::TRANSCODED_TAG)
  end

  it "adds the captions track to the master playlist when the audio job made captions" do
    transcode = encoded
    video_storage.put_hls("#{transcode.output_prefix}#{Video::Captions::DIR}/#{Video::Playlists::INDEX}", "#EXTM3U\n")

    described_class.perform_now(transcode)

    expect(transcode.reload).to be_ready
    expect(video_storage.read(transcode.master_key))
      .to include(%(#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="#{Video::Playlists::SUBTITLES_GROUP}"),
                  %(LANGUAGE="#{Rails.configuration.x.transcription.language}"))
  end

  it "leaves captions out of the master playlist when there are none" do
    transcode = encoded

    described_class.perform_now(transcode)

    expect(video_storage.read(transcode.master_key)).not_to include("SUBTITLES")
  end

  it "fails without tagging when verification fails" do
    transcode = encoded
    video_storage.delete_prefix("#{transcode.output_prefix}stream_")

    described_class.perform_now(transcode)

    expect(transcode.reload).to be_failed
    expect(transcode.failure_reason).to be_present
    expect(video_storage.tags(transcode.source_key)).to be_empty
  end

  it "removes superseded attempts' output once the new one is ready" do
    old = encoded(:short)
    described_class.perform_now(old)
    newer = old.media_file.start_transcode!(old.source_key)
    PlanTranscodeJob.perform_now(newer)
    newer.reload.chunks.each { |chunk| chunk.job_class.perform_now(chunk) }

    perform_enqueued_jobs(only: CleanupTranscodeJob) { described_class.perform_now(newer.reload) }

    expect(video_storage.list(old.output_prefix)).to be_empty
    expect(video_storage.exist?(newer.master_key)).to be(true)
  end

  it "does nothing unless assembling" do
    transcode = encoded
    transcode.update!(status: "superseded")

    described_class.perform_now(transcode)

    expect(video_storage.exist?(transcode.master_key)).to be(false)
  end
end
