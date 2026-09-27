# frozen_string_literal: true

class AssembleTranscodeJob < ApplicationJob
  queue_as :default

  def perform(transcode); end
end
