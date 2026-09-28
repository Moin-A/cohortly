# frozen_string_literal: true

require "rails_helper"
require "sidekiq/api"

RSpec.describe SweepStuckTranscodesJob, type: :job do
  include ActiveJob::TestHelper

  let(:latency) { 0 }
  let(:slice_length) { Video::SEGMENT_SECONDS * 10 }
  let(:media_file) { MediaFile.create!(status: "processing") }
  let(:transcode) do
    t = media_file.start_transcode!("uploads/x.mp4")
    t.update!(status: "encoding", duration: slice_length, pieces_total: 1)
    t
  end
  let(:deadline) { described_class.encoding_deadline(TranscodeChunk.new(duration_seconds: slice_length)) }

  before do
    allow(Sidekiq::Queue).to receive(:new).and_return(instance_double(Sidekiq::Queue, latency:))
    clear_enqueued_jobs
  end

  def chunk(status:, attempts: 1, kind: "video", started_ago: nil, updated_ago: 0.seconds)
    c = transcode.chunks.create!(index: transcode.chunks.count, kind:, start_seconds: 0,
                                 duration_seconds: slice_length, status:, attempts:,
                                 started_at: started_ago&.ago)
    c.update_columns(updated_at: updated_ago.ago)
    c
  end

  it "re-queues an encoding chunk past its deadline and resets it to pending" do
    stuck = chunk(status: "encoding", started_ago: deadline + 1.minute)

    expect { described_class.perform_now }.to have_enqueued_job(EncodeChunkJob).with(stuck)
    expect(stuck.reload).to be_pending
  end

  it "re-queues a stuck chunk only once, even if the sweep runs again before the new job starts" do
    stuck = chunk(status: "encoding", started_ago: deadline + 1.minute)

    described_class.perform_now
    described_class.perform_now

    expect(EncodeChunkJob).to have_been_enqueued.with(stuck).exactly(:once)
  end

  it "leaves an encoding chunk within its deadline alone" do
    chunk(status: "encoding", started_ago: deadline - 1.minute)

    expect { described_class.perform_now }.not_to have_enqueued_job(EncodeChunkJob)
  end

  it "re-queues a pending chunk only when it is older than queue latency + grace" do
    lost = chunk(status: "pending", updated_ago: described_class::PENDING_GRACE + 1.minute)
    chunk(status: "pending", updated_ago: described_class::PENDING_GRACE - 1.minute)

    expect { described_class.perform_now }.to have_enqueued_job(EncodeChunkJob).with(lost).exactly(:once)
  end

  context "with a long queue backlog" do
    let(:latency) { (described_class::PENDING_GRACE * 3).to_i }

    it "doesn't treat chunks that are just waiting in line as lost" do
      chunk(status: "pending", updated_ago: described_class::PENDING_GRACE * 2)

      expect { described_class.perform_now }.not_to have_enqueued_job(EncodeChunkJob)
    end
  end

  it "re-queues audio pieces with the audio job" do
    audio = chunk(status: "pending", kind: "audio", updated_ago: described_class::PENDING_GRACE + 1.minute)

    expect { described_class.perform_now }.to have_enqueued_job(EncodeAudioJob).with(audio)
  end

  it "fails a chunk that reached MAX_ATTEMPTS, and with it the transcode and video" do
    stuck = chunk(status: "encoding", attempts: described_class::MAX_ATTEMPTS, started_ago: deadline + 1.minute)

    expect { described_class.perform_now }.not_to have_enqueued_job(EncodeChunkJob)
    expect(stuck.reload).to be_failed
    expect(transcode.reload).to be_failed
    expect(media_file.reload).to be_failed
  end

  it "re-runs planning and assembly that stalled" do
    planning = media_file.start_transcode!("uploads/y.mp4")
    planning.update_columns(updated_at: (described_class::STAGE_TIMEOUT + 1.minute).ago)
    other = MediaFile.create!(status: "processing").start_transcode!("uploads/z.mp4")
    other.update_columns(status: "assembling", updated_at: (described_class::STAGE_TIMEOUT + 1.minute).ago)
    clear_enqueued_jobs

    expect { described_class.perform_now }
      .to have_enqueued_job(PlanTranscodeJob).with(planning).and have_enqueued_job(AssembleTranscodeJob).with(other)
  end

  it "ignores chunks of transcodes that aren't encoding" do
    chunk(status: "pending", updated_ago: 1.day)
    transcode.update!(status: "superseded")

    expect { described_class.perform_now }.not_to have_enqueued_job(EncodeChunkJob)
  end
end
