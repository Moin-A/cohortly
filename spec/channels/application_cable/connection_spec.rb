# frozen_string_literal: true

require "rails_helper"

RSpec.describe ApplicationCable::Connection, type: :channel do
  let(:user) { Student.create!(email: "student@example.com", password: "password123") }

  # What the React app's Action Cable client offers when it opens /cable.
  def protocols(*extra) = { "Sec-WebSocket-Protocol" => [ "actioncable-v1-json", *extra ].join(", ") }

  it "connects as the access token's user" do
    connect "/cable", headers: protocols(Globals::CABLE_BEARER_PROTOCOL, AccessToken.encode(user))

    expect(connection.current_user).to eq(user)
  end

  it "refuses a connection without a token" do
    expect { connect "/cable", headers: protocols }.to have_rejected_connection
  end

  it "refuses bearer with no token after it" do
    expect { connect "/cable", headers: protocols(Globals::CABLE_BEARER_PROTOCOL) }.to have_rejected_connection
  end

  it "refuses a forged token" do
    expect { connect "/cable", headers: protocols(Globals::CABLE_BEARER_PROTOCOL, "forged") }
      .to have_rejected_connection
  end

  it "refuses an expired token" do
    token = AccessToken.encode(user)

    travel(Globals::ACCESS_TOKEN_TTL + 1.second) do
      expect { connect "/cable", headers: protocols(Globals::CABLE_BEARER_PROTOCOL, token) }
        .to have_rejected_connection
    end
  end

  it "ignores a token in the URL" do
    expect { connect "/cable?token=#{AccessToken.encode(user)}", headers: protocols }.to have_rejected_connection
  end
end
