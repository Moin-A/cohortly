# frozen_string_literal: true

require "rails_helper"

RSpec.describe ApplicationCable::Connection, type: :channel do
  let(:user) { Student.create!(email: "student@example.com", password: "password123") }

  it "connects as the ticket's user" do
    connect "/cable?ticket=#{CGI.escape(CableTicket.issue(user))}"

    expect(connection.current_user).to eq(user)
  end

  it "refuses a connection without a ticket" do
    expect { connect "/cable" }.to have_rejected_connection
  end

  it "refuses a forged ticket" do
    expect { connect "/cable?ticket=forged" }.to have_rejected_connection
  end

  it "refuses an access token in place of a ticket" do
    expect { connect "/cable?ticket=#{AccessToken.encode(user)}" }.to have_rejected_connection
  end

  it "refuses an expired ticket" do
    ticket = CableTicket.issue(user)

    travel(Globals::CABLE_TICKET_TTL + 1.second) do
      expect { connect "/cable?ticket=#{CGI.escape(ticket)}" }.to have_rejected_connection
    end
  end
end
