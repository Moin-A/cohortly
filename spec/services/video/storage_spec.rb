# frozen_string_literal: true

require "rails_helper"
require "net/http"

RSpec.describe Video::Storage, :video_storage do
  let(:prefix) { "spec/#{SecureRandom.hex(6)}/" }

  it "puts and reads an object" do
    video_storage.put("#{prefix}a.txt", "hello", content_type: "text/plain")

    expect(video_storage.read("#{prefix}a.txt")).to eq("hello")
    expect(video_storage.exist?("#{prefix}a.txt")).to be(true)
    expect(video_storage.exist?("#{prefix}missing.txt")).to be(false)
  end

  it "sets HLS content types from the extension" do
    video_storage.put_hls("#{prefix}index.m3u8", "#EXTM3U\n")
    video_storage.put_hls("#{prefix}seg_00000.ts", "ts")
    client = video_storage.instance_variable_get(:@client)

    expect(client.head_object(bucket: video_storage.bucket, key: "#{prefix}index.m3u8").content_type)
      .to eq(described_class::CONTENT_TYPES.fetch(".m3u8"))
    expect(client.head_object(bucket: video_storage.bucket, key: "#{prefix}seg_00000.ts").content_type)
      .to eq(described_class::CONTENT_TYPES.fetch(".ts"))
  end

  it "uploads and downloads a file" do
    Dir.mktmpdir do |dir|
      source = File.join(dir, "in.bin")
      File.binwrite(source, Random.bytes(1024))
      video_storage.upload_file("#{prefix}in.bin", source, content_type: "application/octet-stream")
      target = File.join(dir, "nested", "out.bin")
      video_storage.download("#{prefix}in.bin", target)

      expect(File.binread(target)).to eq(File.binread(source))
    end
  end

  it "lists and deletes by prefix, including an empty prefix" do
    3.times { |i| video_storage.put("#{prefix}x/#{i}", "x", content_type: "text/plain") }

    expect(video_storage.list("#{prefix}x/").size).to eq(3)
    video_storage.delete_prefix("#{prefix}x/")
    expect(video_storage.list("#{prefix}x/")).to be_empty
    expect { video_storage.delete_prefix("#{prefix}nothing-here/") }.not_to raise_error
  end

  it "tags objects" do
    video_storage.put("#{prefix}orig", "x", content_type: "video/mp4")
    video_storage.tag("#{prefix}orig", described_class::TRANSCODED_TAG)

    expect(video_storage.tags("#{prefix}orig")).to eq(described_class::TRANSCODED_TAG)
  end

  it "presigns GET URLs that work without credentials" do
    video_storage.put("#{prefix}p.txt", "signed", content_type: "text/plain")

    expect(Net::HTTP.get(URI(video_storage.url_for("#{prefix}p.txt")))).to eq("signed")
  end

  it "turns connection failures into StorageUnavailable" do
    options = Rails.configuration.x.video_storage.client_options.merge(endpoint: "http://localhost:1", retry_limit: 0)
    client = Aws::S3::Client.new(**options)
    broken = described_class.new(client:, bucket: "nope")

    expect { broken.read("x") }.to raise_error(Video::StorageUnavailable)
  end
end
