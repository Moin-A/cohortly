# frozen_string_literal: true

require "rails_helper"

RSpec.describe Embeddings::Client do
  let(:user) { Student.create!(email: "s@example.com", password: "password123") }
  let(:client) { described_class.new(url: "http://embeddings.test:8000/") }
  let(:http) { instance_double(Net::HTTP) }

  def answer(response_class, code, body)
    response_class.new("1.1", code, "").tap { |r| allow(r).to receive(:body).and_return(body) }
  end

  before { allow(Net::HTTP).to receive(:start).and_yield(http) }

  it "posts the query with the user's access token and returns the answer" do
    sent = nil
    allow(http).to receive(:request) { |request| sent = request; answer(Net::HTTPOK, "200", { answer: "a", sources: [] }.to_json) }

    expect(client.search(3, "budget", user:, activity_ids: [ 12 ])).to eq("answer" => "a", "sources" => [])
    expect(Net::HTTP).to have_received(:start).with("embeddings.test", 8000, hash_including(use_ssl: false,
      open_timeout: Globals::EMBEDDINGS_OPEN_TIMEOUT, read_timeout: Globals::EMBEDDINGS_READ_TIMEOUT))
    expect(sent.path).to eq("/media_files/3/search")
    expect(JSON.parse(sent.body)).to eq("query" => "budget", "activity_ids" => [ 12 ])
    expect(AccessToken.decode(sent["Authorization"].delete_prefix("Bearer "))["sub"]).to eq(user.id.to_s)
  end

  it "raises Error when the service answers with an error" do
    allow(http).to receive(:request).and_return(answer(Net::HTTPInternalServerError, "500", "oops"))

    expect { client.search(3, "budget", user:) }.to raise_error(Embeddings::Error, /500/)
  end

  it "raises Error when the service can't be reached" do
    allow(Net::HTTP).to receive(:start).and_raise(Errno::ECONNREFUSED)

    expect { client.search(3, "budget", user:) }.to raise_error(Embeddings::Error, /ECONNREFUSED/)
  end

  it "raises Error when the answer isn't JSON" do
    allow(http).to receive(:request).and_return(answer(Net::HTTPOK, "200", "<html>"))

    expect { client.search(3, "budget", user:) }.to raise_error(Embeddings::Error)
  end
end
