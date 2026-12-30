# frozen_string_literal: true

module Types
  class MediaFileType < BaseObject
    description "A recording of a class."

    field :id, ID, null: false
    field :ready, Boolean, null: false, description: "Whether it can be watched yet (GET /api/recordings/:id/hls/master.m3u8)."

    def ready = object.hls_key.present?
  end
end
