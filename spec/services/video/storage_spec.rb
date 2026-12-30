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

  it "presigns many files at once, for as long as asked" do
    keys = [ "#{prefix}seg_00000.ts", "#{prefix}a b+c.ts" ]
    keys.each { |key| video_storage.put(key, key, content_type: "video/mp2t") }

    urls = video_storage.urls_for(keys, expires_in: 3.hours)

    expect(urls.map { |url| Net::HTTP.get(URI(url)) }).to eq(keys)
    expect(urls).to all(include("X-Amz-Expires=10800"))
    expect(Net::HTTP.get_response(URI(urls.first.sub("seg_00000", "seg_00001"))).code).to eq("403")
  end

  describe "multipart uploads" do
    let(:key) { "#{prefix}recording.webm" }

    # Parts go up the way a browser sends them: a plain PUT to a presigned URL.
    def put_part(url, body)
      uri = URI(url)
      request = Net::HTTP::Put.new(uri).tap { |r| r.body = body }
      Net::HTTP.start(uri.host, uri.port) { |http| http.request(request) }
    end

    it "assembles parts uploaded to presigned URLs, in part order" do
      upload_id = video_storage.start_multipart_upload(key, content_type: "video/webm")
      # S3 requires every part but the last to be at least 5 MB.
      first = "a" * 5.megabytes
      last = "b" * 10

      put_part(video_storage.part_upload_url(key, upload_id:, part_number: 2), last)
      put_part(video_storage.part_upload_url(key, upload_id:, part_number: 1), first)
      video_storage.complete_multipart_upload(key, upload_id:)

      expect(video_storage.read(key)).to eq(first + last)
    end

    it "accepts a single small part" do
      upload_id = video_storage.start_multipart_upload(key, content_type: "video/webm")
      put_part(video_storage.part_upload_url(key, upload_id:, part_number: 1), "tiny")
      video_storage.complete_multipart_upload(key, upload_id:)

      expect(video_storage.read(key)).to eq("tiny")
    end

    it "refuses to complete an upload with no parts" do
      upload_id = video_storage.start_multipart_upload(key, content_type: "video/webm")

      expect { video_storage.complete_multipart_upload(key, upload_id:) }.to raise_error(Video::Storage::NoParts)
    end

    it "aborts an upload, leaving no object" do
      upload_id = video_storage.start_multipart_upload(key, content_type: "video/webm")
      put_part(video_storage.part_upload_url(key, upload_id:, part_number: 1), "tiny")
      video_storage.abort_multipart_upload(key, upload_id:)

      expect(video_storage.exist?(key)).to be(false)
    end
  end

  it "lets pages on the app's address read files, and no other site's" do
    video_storage.put("#{prefix}seg.ts", "video", content_type: "video/mp2t")
    video_storage.allow_browser_access!("https://app.cohortly.test")
    allowed = ->(origin) { Net::HTTP.get_response(URI(video_storage.url_for("#{prefix}seg.ts")), { "Origin" => origin })["Access-Control-Allow-Origin"] }

    expect(allowed.call("https://app.cohortly.test")).to eq("https://app.cohortly.test")
    expect(allowed.call("https://other.test")).to be_nil
  end

  it "turns connection failures into StorageUnavailable" do
    options = Rails.configuration.x.video_storage.client_options.merge(endpoint: "http://localhost:1", retry_limit: 0)
    client = Aws::S3::Client.new(**options)
    broken = described_class.new(client:, bucket: "nope")

    expect { broken.read("x") }.to raise_error(Video::StorageUnavailable)
  end
end
