require 'rails_helper'
require 'vips'

RSpec.describe MediaFile, type: :model do
  include ActiveJob::TestHelper

  def attach(media_file, content_type:, filename: "file", bytes: "data")
    media_file.file.attach(
      io: StringIO.new(bytes),
      filename: filename,
      content_type: content_type
    )
    media_file
  end

  describe "content type validation" do
    it "is invalid when the file is a disallowed content type" do
      media_file = attach(MediaFile.new, content_type: "text/plain", filename: "note.txt")

      expect(media_file).not_to be_valid
      expect(media_file.errors[:file]).to be_present
    end

    it "is valid with an allowed image content type" do
      media_file = attach(MediaFile.new, content_type: "image/png", filename: "photo.png")

      expect(media_file).to be_valid
    end
  end

  describe "size limit" do
    it "accepts an image at the size limit" do
      media_file = attach(MediaFile.new, content_type: "image/png", filename: "big.png")
      allow(media_file.file.blob).to receive(:byte_size).and_return(MediaFile::IMAGE_SIZE_LIMIT)

      expect(media_file).to be_valid
    end

    it "rejects an image over the size limit" do
      media_file = attach(MediaFile.new, content_type: "image/png", filename: "big.png")
      allow(media_file.file.blob).to receive(:byte_size).and_return(MediaFile::IMAGE_SIZE_LIMIT + 1)

      expect(media_file).not_to be_valid
      expect(media_file.errors[:file]).to be_present
    end
  end

  describe "image normalization on save" do
    it "normalizes an oversized image to a JPEG within the pixel budget" do
      oversized = Vips::Image.black(4000, 3000).jpegsave_buffer # 12 MP
      media_file = MediaFile.new
      media_file.file.attach(io: StringIO.new(oversized), filename: "big.jpg", content_type: "image/jpeg")

      media_file.save!

      stored = media_file.file.download
      image = Vips::Image.new_from_buffer(stored, "")
      expect(image.get("vips-loader")).to match(/jpeg/)
      expect(image.width * image.height).to be <= ImageNormalizer::PIXEL_BUDGET
    end
  end

  describe "blurhash" do
    it "computes a blurhash for an image upload on save" do
      original = Vips::Image.black(800, 600).jpegsave_buffer
      media_file = MediaFile.new
      media_file.file.attach(io: StringIO.new(original), filename: "photo.jpg", content_type: "image/jpeg")

      media_file.save!

      expect(Blurhash.components(media_file.blurhash)).to eq([ 4, 4 ])
    end

    it "keeps the blurhash on a later save without a new upload" do
      original = Vips::Image.black(800, 600).jpegsave_buffer
      media_file = MediaFile.new
      media_file.file.attach(io: StringIO.new(original), filename: "photo.jpg", content_type: "image/jpeg")
      media_file.save!
      original_hash = media_file.blurhash

      media_file.update!(description: "changed")

      expect(media_file.blurhash).to eq(original_hash)
    end
  end

  describe "dimensions" do
    it "records the normalized image's width and height on save" do
      # 4000x3000 is over budget; after normalization it is scaled down, so the
      # stored dimensions should reflect the normalized image, not the original.
      original = Vips::Image.black(4000, 3000).jpegsave_buffer
      media_file = MediaFile.new
      media_file.file.attach(io: StringIO.new(original), filename: "big.jpg", content_type: "image/jpeg")

      media_file.save!

      expect(media_file.width * media_file.height).to be <= ImageNormalizer::PIXEL_BUDGET
      expect(media_file.width).to be_positive
      expect(media_file.height).to be_positive
    end
  end

  describe "focal point" do
    it "defaults to the center (0.0, 0.0)" do
      expect(MediaFile.new.focus_x).to eq(0.0)
      expect(MediaFile.new.focus_y).to eq(0.0)
    end

    it "is invalid when focus is outside -1.0..1.0" do
      media_file = MediaFile.new(focus_x: 1.5, focus_y: -2.0)

      expect(media_file).not_to be_valid
      expect(media_file.errors[:focus_x]).to be_present
      expect(media_file.errors[:focus_y]).to be_present
    end

    it "accepts focus at the edges of the range" do
      media_file = MediaFile.new(focus_x: -1.0, focus_y: 1.0)

      media_file.valid?

      expect(media_file.errors[:focus_x]).to be_empty
      expect(media_file.errors[:focus_y]).to be_empty
    end
  end

  describe "background color" do
    it "records a background color for an image upload on save" do
      original = (Vips::Image.black(200, 150) + [ 200, 30, 30 ]).cast(:uchar).jpegsave_buffer
      media_file = MediaFile.new
      media_file.file.attach(io: StringIO.new(original), filename: "red.jpg", content_type: "image/jpeg")

      media_file.save!

      expect(media_file.background_color).to match(/\A#\h{6}\z/)
    end
  end

  describe "small variant" do
    it "produces a thumbnail within 640x360" do
      original = Vips::Image.black(2000, 1500).jpegsave_buffer
      media_file = MediaFile.new
      media_file.file.attach(io: StringIO.new(original), filename: "big.jpg", content_type: "image/jpeg")
      media_file.save!

      variant = media_file.file.variant(:small).processed
      image = Vips::Image.new_from_buffer(variant.download, "")

      expect(image.width).to be <= 640
      expect(image.height).to be <= 360
    end
  end

  describe "video and audio size limits" do
    it "accepts a video at VIDEO_SIZE_LIMIT and rejects one byte more" do
      media_file = attach(MediaFile.new, content_type: "video/mp4", filename: "clip.mp4")
      allow(media_file.file.blob).to receive(:byte_size).and_return(MediaFile::VIDEO_SIZE_LIMIT)
      expect(media_file).to be_valid

      allow(media_file.file.blob).to receive(:byte_size).and_return(MediaFile::VIDEO_SIZE_LIMIT + 1)
      expect(media_file).not_to be_valid
    end

    it "keeps audio at AUDIO_SIZE_LIMIT" do
      media_file = attach(MediaFile.new, content_type: "audio/mpeg", filename: "a.mp3")
      allow(media_file.file.blob).to receive(:byte_size).and_return(MediaFile::AUDIO_SIZE_LIMIT + 1)

      expect(media_file).not_to be_valid
    end
  end

  describe "#apply_poster!" do
    it "attaches the poster and runs it through the image pipeline" do
      media_file = MediaFile.create!
      media_file.apply_poster!(Vips::Image.black(320, 180).jpegsave_buffer)
      media_file.reload

      expect(media_file.poster).to be_attached
      expect(media_file.blurhash).to be_present
      expect([ media_file.width, media_file.height ]).to eq([ 320, 180 ])
      expect(media_file.background_color).to be_present
    end
  end

  describe "video upload hook" do
    def video_upload
      { io: File.open(VideoClips.path(:short)), filename: "clip.mp4", content_type: "video/mp4" }
    end

    it "starts a new video as processing and enqueues StartTranscodeJob with the blob id" do
      media_file = MediaFile.create!(file: video_upload)

      expect(media_file).to be_processing
      expect(StartTranscodeJob).to have_been_enqueued.with(media_file, media_file.file.blob.id)
    end

    it "leaves images ready and enqueues nothing" do
      png = Vips::Image.black(8, 8).pngsave_buffer

      expect { MediaFile.create!(file: { io: StringIO.new(png), filename: "a.png", content_type: "image/png" }) }
        .not_to have_enqueued_job(StartTranscodeJob)
    end

    it "does not enqueue on a save without a new upload" do
      media_file = MediaFile.create!(file: video_upload)

      expect { media_file.update!(description: "hi") }.not_to have_enqueued_job(StartTranscodeJob)
    end
  end

  describe "#start_transcode!" do
    it "publishes transcript.deleted for its own media_file_id when it supersedes a previous attempt" do
      media_file = MediaFile.create!(status: "processing")
      media_file.start_transcode!("uploads/#{media_file.id}/first.mp4")

      expect(Video::TranscriptEvents).to receive(:publish)
        .with(Video::TranscriptEvents::DELETED_ROUTING_KEY, { media_file_id: media_file.id })

      media_file.start_transcode!("uploads/#{media_file.id}/second.mp4")
    end

    it "does not publish transcript.deleted on the very first transcode (nothing to delete yet)" do
      media_file = MediaFile.create!(status: "processing")

      expect(Video::TranscriptEvents).not_to receive(:publish)

      media_file.start_transcode!("uploads/#{media_file.id}/first.mp4")
    end
  end
end
