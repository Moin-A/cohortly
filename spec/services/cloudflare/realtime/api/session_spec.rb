# frozen_string_literal: true

require "rails_helper"

# Each example checks that the client sends exactly the request recorded
# from Cloudflare, then handles Cloudflare's recorded answer.
RSpec.describe Cloudflare::Realtime::Api::Session, :cloudflare_realtime do
  def api(name)
    described_class.new(configuration: realtime_configuration, client: replaying(name))
  end

  let(:teacher_session) { session_id_in("publisher_tracks_new_local") }
  let(:student_session) { session_id_in("viewer_tracks_new_remote") }

  describe "#create" do
    it "returns the new session's id" do
      expect(api("publisher_session_new").create.session_id).to eq(teacher_session)
    end
  end

  describe "#push_tracks" do
    it "pushes the teacher's tracks and returns the SDP answer for their browser" do
      offer = recording("publisher_tracks_new_local").dig("request", "body", "sessionDescription", "sdp")
      result = api("publisher_tracks_new_local").push_tracks(
        teacher_session,
        offer_sdp: offer,
        tracks: [ { mid: "0", track_name: "audio" }, { mid: "1", track_name: "video" } ]
      )

      expect(result.sdp_type).to eq("answer")
      expect(result.sdp).to start_with("v=0")
      expect(result.requires_renegotiation?).to be(false)
      expect(result.tracks.map(&:track_name)).to eq(%w[audio video])
    end
  end

  describe "#pull_tracks" do
    it "pulls the teacher's tracks and returns Cloudflare's offer for the student's browser" do
      result = api("viewer_tracks_new_remote").pull_tracks(
        student_session, from_session_id: teacher_session, track_names: %w[video audio]
      )

      expect(result.sdp_type).to eq("offer")
      expect(result.sdp).to start_with("v=0")
      expect(result.requires_renegotiation?).to be(true)
      expect(result.tracks.map { |t| [ t.mid, t.track_name, t.session_id ] }).to eq([
        [ "0", "video", teacher_session ],
        [ "1", "audio", teacher_session ]
      ])
    end
  end

  describe "#renegotiate" do
    it "sends the student's SDP answer" do
      answer = recording("viewer_renegotiate").dig("request", "body", "sessionDescription", "sdp")
      expect(api("viewer_renegotiate").renegotiate(student_session, answer_sdp: answer)).to be_nil
    end
  end

  describe "#show" do
    it "lists the session's tracks, and says the teacher is still publishing" do
      result = api("publisher_session_get").show(teacher_session)

      expect(result.session_id).to eq(teacher_session)
      expect(result.tracks.map { |t| [ t.mid, t.track_name, t.status ] }).to eq([
        [ "0", "audio", "active" ],
        [ "1", "video", "active" ]
      ])
      expect(result).to be_publishing
    end
  end

  describe "#close_tracks" do
    it "force-closes a student's tracks" do
      result = api("viewer_tracks_close").close_tracks(student_session, mids: %w[0 1])
      expect(result.tracks.map(&:mid)).to eq(%w[0 1])
      expect(result.sdp).to be_nil
    end

    it "force-closes the teacher's tracks" do
      expect(api("publisher_tracks_close").close_tracks(teacher_session, mids: %w[0 1]).tracks.map(&:mid)).to eq(%w[0 1])
    end
  end
end
