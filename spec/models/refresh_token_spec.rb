# frozen_string_literal: true

require "rails_helper"

RSpec.describe RefreshToken do
  let(:user) { User.create!(email: "rt@example.com", password: "password123") }

  describe ".issue!" do
    it "generates the secret and stores only its digest" do
      token = described_class.issue!(user)

      expect(token.raw_token).to be_present
      expect(token.token_digest).to eq(described_class.digest(token.raw_token))
      expect(described_class.find(token.id).raw_token).to be_nil
    end

    it "expires after the token lifetime" do
      freeze_time do
        expect(described_class.issue!(user).expires_at).to eq(Globals::REFRESH_TOKEN_LIFETIME.from_now)
      end
    end
  end

  describe "#cookie" do
    it "holds the secret and expires with the token" do
      token = described_class.issue!(user)

      expect(token.cookie).to include(value: token.raw_token, httponly: true, same_site: :strict,
                                      path: Globals::REFRESH_COOKIE_PATH, expires: token.expires_at)
    end
  end

  describe ".rotate!" do
    let!(:token) { described_class.issue!(user) }
    let(:raw) { token.raw_token }

    it "revokes the presented token and issues a new one" do
      replacement = described_class.rotate!(raw)

      expect(replacement.user).to eq(user)
      expect(replacement.raw_token).not_to eq(raw)
      expect(token.reload.revoked_at).to be_present
    end

    it "refuses unknown and expired tokens" do
      expect(described_class.rotate!("nope")).to be_nil
      travel(Globals::REFRESH_TOKEN_LIFETIME + 1.second) { expect(described_class.rotate!(raw)).to be_nil }
    end

    it "allows a second use just after rotation (two tabs refreshing at once)" do
      described_class.rotate!(raw)

      travel(Globals::REFRESH_TOKEN_REUSE_GRACE - 1.second) do
        expect(described_class.rotate!(raw)).to be_present
      end
    end

    it "treats a later reuse as theft and signs the user out everywhere" do
      described_class.rotate!(raw)

      travel(Globals::REFRESH_TOKEN_REUSE_GRACE + 1.second) do
        expect(described_class.rotate!(raw)).to be_nil
      end
      expect(user.refresh_tokens.active).to be_empty
    end
  end
end
