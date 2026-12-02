# frozen_string_literal: true

require "rails_helper"

RSpec.describe "MediaFiles", type: :request do
  describe "GET /media_files/new" do
    it "renders the form" do
      get new_media_file_path

      expect(response).to have_http_status(:ok)
      expect(response.body).to include("New media file")
    end
  end

  describe "POST /media_files" do
    it "creates a media file and redirects" do
      expect {
        post media_files_path, params: { media_file: { description: "a clip" } }
      }.to change(MediaFile, :count).by(1)

      expect(response).to redirect_to(root_path)
      expect(MediaFile.last.description).to eq("a clip")
    end

    it "persists the focal point" do
      post media_files_path, params: { media_file: { description: "x", focus_x: "0.5", focus_y: "-0.25" } }

      expect(MediaFile.last.focus_x).to eq(0.5)
      expect(MediaFile.last.focus_y).to eq(-0.25)
    end
  end
end
