# frozen_string_literal: true

require "rails_helper"

# Starting a live class, and connecting to it. Cloudflare's sessions/new is
# replayed from spec/fixtures/cloudflare_realtime, never called for real.
RSpec.describe "API live sessions", :cloudflare_realtime, type: :request do
  let(:teacher) { Teacher.create!(email: "teacher@example.com", password: "password123") }
  let(:student) { Student.create!(email: "student@example.com", password: "password123") }
  let(:stranger) { Student.create!(email: "stranger@example.com", password: "password123") }
  let(:cohort) { Cohort.create!(teacher:, title: "Rails payments") }
  let(:json) { response.parsed_body }

  before { cohort.enrollments.create!(student:) }

  def as(user) = { "Authorization" => "Bearer #{AccessToken.encode(user)}" }

  # The Cloudflare client the controller builds, answering with the recorded
  # sessions/new.
  def cloudflare_answers(name)
    api = Cloudflare::Realtime::Api::Session.new(configuration: realtime_configuration, client: replaying(name))
    allow(Cloudflare::Realtime::Api::Session).to receive(:new).and_return(api)
  end

  describe "POST /api/live_sessions/:id/start" do
    let(:live_session) { cohort.live_sessions.create!(status: "scheduled") }

    def start(user) = post("/api/live_sessions/#{live_session.id}/start", headers: as(user), as: :json)

    it "lets the cohort's teacher start a planned class" do
      start(teacher)

      expect(response).to have_http_status(:ok)
      expect(json).to include("id" => live_session.id, "status" => "starting")
    end

    it "refuses while another class is live" do
      cohort.live_sessions.create!(status: "live")

      start(teacher)

      expect(response).to have_http_status(:conflict)
      expect(live_session.reload).to be_scheduled
    end

    it "takes over from a class that was started but never got on air" do
      earlier = cohort.live_sessions.create!(status: "starting")

      start(teacher)

      expect(live_session.reload).to be_starting
      expect(earlier.reload).to be_scheduled
    end

    it "refuses a class that was already held" do
      live_session.update!(status: "ended")

      start(teacher)

      expect(response).to have_http_status(:conflict)
      expect(live_session.reload).to be_ended
    end

    it "refuses a student" do
      start(student)

      expect(response).to have_http_status(:forbidden)
    end

    it "hides the class from anyone outside the cohort" do
      start(stranger)

      expect(response).to have_http_status(:not_found)
    end

    it "needs a signed-in user" do
      post "/api/live_sessions/#{live_session.id}/start", as: :json

      expect(response).to have_http_status(:unauthorized)
    end
  end

  describe "POST /api/live_sessions/:id/participant" do
    let(:live_session) { cohort.live_sessions.create! }
    let(:cloudflare_session_id) { recording("publisher_session_new").dig("response", "body", "sessionId") }

    def connect(user) = post("/api/live_sessions/#{live_session.id}/participant", headers: as(user), as: :json)

    it "connects the teacher to Cloudflare while the class is starting" do
      cloudflare_answers("publisher_session_new")

      connect(teacher)

      expect(response).to have_http_status(:created)
      expect(json).to include("role" => "teacher", "status" => "connecting")
      expect(json).not_to have_key("cloudflare_session_id")
      expect(live_session.reload.teacher.cloudflare_session_id).to eq(cloudflare_session_id)
    end

    it "connects an enrolled student once the class is live" do
      live_session.update!(status: "live")
      cloudflare_answers("viewer_session_new")

      connect(student)

      expect(response).to have_http_status(:created)
      expect(json).to include("role" => "student")
      expect(live_session.students.sole.user).to eq(student)
    end

    it "reuses the participant row on a reconnect, with the new Cloudflare session" do
      cloudflare_answers("publisher_session_new")
      LiveSessionParticipant::Teacher.create!(live_session:, user: teacher, cloudflare_session_id: "old", status: "left")

      connect(teacher)

      expect(live_session.participants.sole).to have_attributes(cloudflare_session_id:, status: "connecting")
    end

    it "keeps students out until the class is live" do
      connect(student)

      expect(response).to have_http_status(:conflict)
    end

    it "keeps everyone out once the class has ended" do
      live_session.update!(status: "ended")

      connect(teacher)

      expect(response).to have_http_status(:conflict)
    end

    it "hides the class from anyone without an active enrollment" do
      live_session.update!(status: "live")
      cohort.enrollments.find_by!(student:).update!(status: "refunded")

      connect(student)

      expect(response).to have_http_status(:not_found)
    end

    it "says live video isn't set up when Cloudflare has no credentials" do
      allow(Cloudflare::Realtime::Api::Session).to receive(:new).and_return(
        Cloudflare::Realtime::Api::Session.new(configuration: Cloudflare::Realtime::Configuration.new(app_id: nil,
                                                                                                  app_token: nil))
      )

      connect(teacher)

      expect(response).to have_http_status(:service_unavailable)
      expect(live_session.participants).to be_empty
    end

    it "reports Cloudflare failures without saving a participant" do
      allow(Cloudflare::Realtime::Api::Session).to receive(:new).and_return(
        Cloudflare::Realtime::Api::Session.new(configuration: realtime_configuration,
                                               client: ->(*) { [ 500, { "errorDescription" => "boom" } ] })
      )

      connect(teacher)

      expect(response).to have_http_status(:bad_gateway)
      expect(live_session.participants).to be_empty
    end
  end

  describe "running the class" do
    let(:live_session) { cohort.live_sessions.create! }
    let(:session_id) { session_id_in("publisher_tracks_new_local") }
    let(:offer) { recording("publisher_tracks_new_local").dig("request", "body") }
    let(:tracks) { offer["tracks"].map { |t| { mid: t["mid"], track_name: t["trackName"] } } }

    # Plays back several recordings, whichever is asked for.
    def cloudflare_plays(*names)
      client = lambda do |method, path, body|
        name = names.find { |n| recording(n)["request"].values_at("method", "path") == [ method.to_s.upcase, path ] }
        raise "unexpected call to Cloudflare: #{method} #{path}" unless name

        replaying(name).call(method, path, body)
      end
      api = Cloudflare::Realtime::Api::Session.new(configuration: realtime_configuration, client:)
      allow(Cloudflare::Realtime::Api::Session).to receive(:new).and_return(api)
    end

    def connected(user: teacher)
      LiveSessionParticipant::Teacher.create!(live_session:, user:, cloudflare_session_id: session_id)
    end

    def publish(user = teacher, **body)
      post "/api/live_sessions/#{live_session.id}/publish", headers: as(user), as: :json,
                                                          params: { sdp: offer.dig("sessionDescription", "sdp"), tracks:, **body }
    end

    def finish(user = teacher) = post("/api/live_sessions/#{live_session.id}/end", headers: as(user), as: :json)

    describe "POST /api/live_sessions/:id/publish" do
      before { cloudflare_plays("publisher_tracks_new_local") }

      it "puts the class live, tells the cohort, and answers with Cloudflare's SDP" do
        connected

        expect { publish }.to have_broadcasted_to(cohort).from_channel(CohortChannel)
          .with(type: "stream_started", live_session_id: live_session.id)

        expect(response).to have_http_status(:ok)
        expect(json).to include("status" => "live",
                                "sdp" => recording("publisher_tracks_new_local").dig("response", "body", "sessionDescription", "sdp"))
        expect(live_session.reload).to have_attributes(status: "live", started_at: be_present)
        expect(live_session.teacher).to have_attributes(status: "connected", joined_at: be_present, track_names: tracks.pluck(:track_name))
      end

      it "keeps the start time and announces new tracks when the teacher reconnects" do
        connected
        live_session.update!(status: "live", started_at: 10.minutes.ago)

        expect { publish }.to have_broadcasted_to(cohort).from_channel(CohortChannel)
          .with(type: "tracks_changed", live_session_id: live_session.id)
        expect(live_session.reload.started_at).to be_within(1.second).of(10.minutes.ago)
      end

      it "needs the teacher to have connected, and the class not to have ended" do
        publish
        expect(response).to have_http_status(:conflict)

        connected
        live_session.update!(status: "ended")
        publish
        expect(response).to have_http_status(:conflict)
        expect(live_session.reload).to be_ended
      end

      it "refuses tracks it doesn't know, twice the same, or none" do
        connected

        [ [], [ { mid: "0", track_name: "screen" } ], [ { mid: "0", track_name: "audio" }, { mid: "1", track_name: "audio" } ] ].each do |bad|
          publish(tracks: bad)
          expect(response).to have_http_status(:unprocessable_content)
        end
        expect(live_session.reload).to be_starting
      end

      it "stays off air when Cloudflare fails" do
        connected
        allow(Cloudflare::Realtime::Api::Session).to receive(:new).and_wrap_original do |original|
          original.call(configuration: realtime_configuration, client: ->(*) { [ 500, { "errorDescription" => "boom" } ] })
        end

        expect { publish }.not_to have_broadcasted_to(cohort).from_channel(CohortChannel)
        expect(response).to have_http_status(:bad_gateway)
        expect(live_session.reload).to be_starting
      end

      it "is for the cohort's teacher only" do
        publish(student)
        expect(response).to have_http_status(:forbidden)

        publish(stranger)
        expect(response).to have_http_status(:not_found)
      end
    end

    describe "POST /api/live_sessions/:id/end" do
      before { live_session.update!(status: "live", started_at: 1.hour.ago) }

      it "ends it for everyone, closes the video and tells the cohort" do
        cloudflare_plays("publisher_session_get", "publisher_tracks_close")
        connected
        watching = LiveSessionParticipant::Student.create!(live_session:, user: student, status: "connected")

        expect { finish }.to have_broadcasted_to(cohort).from_channel(CohortChannel)
          .with(type: "stream_ended", live_session_id: live_session.id)

        expect(json).to include("status" => "ended")
        expect(live_session.reload).to have_attributes(status: "ended", ended_at: be_present)
        expect(watching.reload).to have_attributes(status: "left", left_at: be_present)
      end

      it "still ends when Cloudflare doesn't answer" do
        connected
        api = Cloudflare::Realtime::Api::Session.new(configuration: realtime_configuration, client: ->(*) { [ 0, nil ] })
        allow(Cloudflare::Realtime::Api::Session).to receive(:new).and_return(api)

        finish

        expect(response).to have_http_status(:ok)
        expect(live_session.reload).to be_ended
      end

      it "changes nothing the second time, and frees the cohort for a new class" do
        finish
        ended_at = live_session.reload.ended_at

        expect { finish }.not_to have_broadcasted_to(cohort).from_channel(CohortChannel)
        expect(response).to have_http_status(:ok)
        expect(live_session.reload.ended_at).to eq(ended_at)
        expect { cohort.live_sessions.create! }.not_to raise_error
      end

      it "works after the teacher's plan has ended, but never for a student" do
        finish(student)
        expect(response).to have_http_status(:forbidden)

        teacher.subscriptions.live.each(&:cancel!)
        finish
        expect(live_session.reload).to be_ended
      end
    end
  end

  describe "watching the class" do
    let(:live_session) { cohort.live_sessions.create!(status: "live", started_at: 5.minutes.ago) }
    let(:calls) { [] }
    let(:answer) { recording("viewer_renegotiate").dig("request", "body", "sessionDescription", "sdp") }

    # Plays back a student's whole connection, in whatever order it's asked for.
    before do
      names = %w[viewer_session_new viewer_tracks_new_remote viewer_renegotiate]
      client = lambda do |method, path, body|
        name = names.find { |n| recording(n)["request"].values_at("method", "path") == [ method.to_s.upcase, path ] }
        raise "unexpected call to Cloudflare: #{method} #{path}" unless name

        calls << name
        replaying(name).call(method, path, body)
      end
      api = Cloudflare::Realtime::Api::Session.new(configuration: realtime_configuration, client:)
      allow(Cloudflare::Realtime::Api::Session).to receive(:new).and_return(api)
    end

    def teacher_on_air(**attributes)
      pulled = recording("viewer_tracks_new_remote").dig("request", "body", "tracks")
      LiveSessionParticipant::Teacher.create!(live_session:, user: teacher, status: "connected",
                                              cloudflare_session_id: pulled.first["sessionId"],
                                              track_names: pulled.pluck("trackName"), **attributes)
    end

    def watch(user = student) = post("/api/live_sessions/#{live_session.id}/watch", headers: as(user), as: :json)

    def accept(user = student, sdp: answer)
      put "/api/live_sessions/#{live_session.id}/watch", headers: as(user), params: { sdp: }, as: :json
    end

    it "offers an enrolled student the teacher's video, and connects them with their answer" do
      teacher_on_air

      watch
      expect(response).to have_http_status(:created)
      expect(response.parsed_body).to eq("sdp" => recording("viewer_tracks_new_remote").dig("response", "body", "sessionDescription", "sdp"))
      expect(live_session.students.sole).to have_attributes(user: student, status: "connecting")

      accept
      expect(response).to have_http_status(:no_content)
      expect(live_session.students.sole).to have_attributes(status: "connected", joined_at: be_present)
      expect(calls).to eq(%w[viewer_session_new viewer_tracks_new_remote viewer_renegotiate])
    end

    it "keeps the time they first joined when they connect again" do
      teacher_on_air
      joined_at = 3.minutes.ago.round
      LiveSessionParticipant::Student.create!(live_session:, user: student, status: "connected", joined_at:)

      watch
      accept

      expect(live_session.students.sole.joined_at).to eq(joined_at)
    end

    it "has nothing to watch before it's live, after it ends, or while the teacher reconnects" do
      teacher_on_air(status: "connecting")
      watch
      expect(response).to have_http_status(:conflict)

      live_session.teacher.update!(status: "connected")
      %w[starting ended].each do |status|
        live_session.update!(status:)
        watch
        expect(response).to have_http_status(:conflict)
      end
      expect(calls).to be_empty
    end

    it "takes no answer from someone who wasn't made an offer" do
      teacher_on_air

      accept

      expect(response).to have_http_status(:conflict)
      expect(calls).to be_empty
    end

    it "is for enrolled students only, and never the teacher" do
      teacher_on_air

      watch(stranger)
      expect(response).to have_http_status(:not_found)

      watch(teacher)
      expect(response).to have_http_status(:forbidden)

      cohort.enrollments.find_by!(student:).update!(status: "cancelled")
      watch
      expect(response).to have_http_status(:not_found)
      expect(calls).to be_empty
    end
  end

  describe "Cohort.liveSession in GraphQL" do
    def seen_by(user)
      post "/graphql", headers: as(user), as: :json, params: {
        query: "query($id: ID!) { cohort(id: $id) { liveSession { status } } }", variables: { id: cohort.id }
      }
      response.parsed_body.dig("data", "cohort", "liveSession")
    end

    it "is the class that's on: for students once it's live, for the teacher while starting too" do
      expect(seen_by(teacher)).to be_nil

      live_session = cohort.live_sessions.create!
      expect(seen_by(teacher)).to eq("status" => "starting")
      expect(seen_by(student)).to be_nil

      live_session.update!(status: "live")
      expect(seen_by(student)).to eq("status" => "live")

      live_session.update!(status: "ended")
      expect(seen_by(teacher)).to be_nil
    end
  end
end
