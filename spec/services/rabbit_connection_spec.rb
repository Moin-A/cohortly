# frozen_string_literal: true

require "rails_helper"

RSpec.describe RabbitConnection do
    it "initialize a RabbitConnection class that has a @connection instance variable" do
        expect(described_class).to respond_to(:new_connection)
    end

    context "when connection is closed" do
        before { described_class.new_connection { |channel| channel.close } }

        it "before starting a new connection ensure older connections are removed" do
           described_class.new_connection { |channel| expect(channel).to be_open }
        end
    end

    context "when the block is done executing" do
        before { described_class.new_connection { |channel| @channel = channel } }
        it "ensure the connection channel is closed" do
            expect(@channel).to be_closed
        end
    end
end
