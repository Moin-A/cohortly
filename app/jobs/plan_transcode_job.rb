# frozen_string_literal: true

class PlanTranscodeJob < ApplicationJob
  queue_as :default

  def perform(transcode); end
end
