# frozen_string_literal: true

require "rails_helper"

# Watching a class recording. The lists of an HLS video come from Rails, to the
# cohort's members only; the pieces come from storage, by signed links.
RSpec.describe "Watching a recording", :fake_video_storage, type: :request do
  let(:teacher) { Teacher.create!(email: "t@example.com", password: "password123") }
  let(:student) { Student.create!(email: "s@example.com", password: "password123") }
  let(:cohort) { teacher.cohorts.create!(title: "React", status: "published", capacity: 10).tap { |c| c.enroll(student) } }
  let(:live_session) { cohort.live_sessions.create!(status: "ended") }
  let(:recording) { live_session.recordings.create!(status: "ready", hls_key: "media/1/hls/2/master.m3u8") }
  let(:master) { "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=2800000\nstream_720p/index.m3u8\n" }

  before do
    video_storage.put("media/1/hls/2/master.m3u8", master)
    video_storage.put("media/1/hls/2/stream_720p/index.m3u8", Video::Playlists.media([ 6.0, 2.5 ]))
  end

  def watch(playlist, user: student, id: recording.id)
    headers = user ? { "Authorization" => "Bearer #{AccessToken.encode(user)}" } : {}
    get "/api/recordings/#{id}/hls/#{playlist}", headers:
  end

  it "gives members the list of qualities as it is, so the browser asks here for those too" do
    [ teacher, student ].each do |user|
      watch("master.m3u8", user:)

      expect(response).to have_http_status(:ok)
      expect(response.media_type).to eq("application/vnd.apple.mpegurl")
      expect(response.body).to eq(master)
    end
  end

  it "swaps each piece in a quality's list for a signed link that lasts the whole class" do
    expect(video_storage).to receive(:urls_for).with(anything, expires_in: Globals::RECORDING_PIECE_URL_TTL).and_call_original

    watch("stream_720p/index.m3u8")

    folder = "https://fake-video-storage.test/media/1/hls/2/stream_720p"
    expect(response.body.lines(chomp: true).grep_v(/^#/)).to eq([ "#{folder}/seg_00000.ts", "#{folder}/seg_00001.ts" ])
    expect(Video::Playlists.durations(response.body)).to eq([ 6.0, 2.5 ])
  end

  it "is only for the cohort's members" do
    watch("master.m3u8", user: nil)
    expect(response).to have_http_status(:unauthorized)

    watch("master.m3u8", user: Student.create!(email: "o@example.com", password: "password123"))
    expect(response).to have_http_status(:not_found)
  end

  it "has nothing for a recording that isn't ready, isn't of a class, or doesn't exist" do
    unfinished = live_session.recordings.create!(status: "processing")
    unattached = MediaFile.create!(status: "ready", hls_key: recording.hls_key, user: teacher)

    [ unfinished.id, unattached.id, 0 ].each do |id|
      watch("master.m3u8", user: teacher, id:)
      expect(response).to have_http_status(:not_found)
    end
  end

  it "gives out lists only, from the recording's own folder" do
    video_storage.put("media/1/hls/2/stream_720p/seg_00000.ts", "video")
    video_storage.put("media/1/hls/index.m3u8", "#EXTM3U\n")

    [ "stream_720p/seg_00000.ts", "../index.m3u8", "..%2Findex.m3u8", "stream_720p/../../index.m3u8" ].each do |path|
      watch(path)
      expect(response).to have_http_status(:not_found)
    end
  end
end
