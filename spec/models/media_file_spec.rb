require 'rails_helper'

RSpec.describe MediaFile, type: :model do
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
end
