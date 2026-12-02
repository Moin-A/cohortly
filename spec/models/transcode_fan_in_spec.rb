# frozen_string_literal: true

require "rails_helper"

# Real threads on real connections: the fan-in must hold under concurrency,
# which transactional tests can't show (threads wouldn't see each other's rows).
RSpec.describe "Transcode fan-in under concurrency", type: :model do
  self.use_transactional_tests = false

  let(:threads) { 5 }
  let(:pieces_per_thread) { 4 }
  let!(:media_file) { MediaFile.create!(status: "processing") }
  let!(:transcode) do
    t = Transcode.create!(media_file:, source_key: "uploads/x", status: "encoding",
                          pieces_total: threads * pieces_per_thread)
    (threads * pieces_per_thread).times do |i|
      t.chunks.create!(index: i, kind: "video", start_seconds: 0, duration_seconds: Video::SEGMENT_SECONDS)
    end
    t
  end

  after do
    TranscodeChunk.where(transcode_id: transcode.id).delete_all
    media_file.update_columns(current_transcode_id: nil)
    Transcode.where(id: transcode.id).delete_all
    media_file.delete
  end

  it "reports completion exactly once, even with every chunk delivered twice" do
    ids = transcode.chunks.pluck(:id)
    results = Queue.new

    workers = ids.each_slice(pieces_per_thread).map do |slice|
      Thread.new do
        ActiveRecord::Base.connection_pool.with_connection do
          (slice + slice).each do |id| # every chunk completes twice
            chunk = TranscodeChunk.find(id)
            results << chunk.transcode.complete_piece!(chunk, segment_durations: [ Video::SEGMENT_SECONDS.to_f ])
          end
        end
      end
    end
    workers.each(&:join)

    outcomes = Array.new(results.size) { results.pop }
    expect(outcomes.count(true)).to eq(1)
    expect(transcode.reload).to have_attributes(pieces_done: transcode.pieces_total, status: "assembling")
  end
end
