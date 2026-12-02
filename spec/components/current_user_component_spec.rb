# frozen_string_literal: true

require "rails_helper"

RSpec.describe CurrentUserComponent, type: :component do
  context "when a user is signed in" do
    it "shows the email and a sign-out button" do
      user = User.new(email: "test@example.com")

      render_inline(described_class.new(current_user: user))

      expect(page).to have_text("Signed in as test@example.com")
      expect(page).to have_button("Sign out")
    end
  end

  context "when there is no user" do
    it "renders nothing" do
      render_inline(described_class.new(current_user: nil))

      expect(page).to have_no_text("Signed in as")
      expect(page).to have_no_button("Sign out")
    end
  end

  context "with a video" do
    let(:user) { User.create!(email: "video@example.com", password: "password123", confirmed_at: Time.current) }
    let!(:media_file) do
      MediaFile.create!(user:, file: { io: File.open(VideoClips.path(:short)), filename: "c.mp4", content_type: "video/mp4" })
    end

    it "shows Processing… while transcoding" do
      render_inline(described_class.new(current_user: user))

      expect(page).to have_text("Processing…")
    end

    it "shows the video is ready" do
      media_file.update_columns(status: "ready")

      render_inline(described_class.new(current_user: user))

      expect(page).to have_text("Ready to play")
    end

    it "explains a failure" do
      media_file.update_columns(status: "failed", failure_reason: "no video stream")

      render_inline(described_class.new(current_user: user))

      expect(page).to have_text("This video couldn't be processed.")
      expect(page).to have_text("no video stream")
    end
  end
end
