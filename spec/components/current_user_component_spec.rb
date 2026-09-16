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
end
