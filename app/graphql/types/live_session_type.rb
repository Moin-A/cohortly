# frozen_string_literal: true

module Types
  class LiveSessionType < BaseObject
    field :id, ID, null: false
    field :status, String, null: false
    field :scheduled_start_at, GraphQL::Types::ISO8601DateTime
    field :scheduled_end_at, GraphQL::Types::ISO8601DateTime
    field :started_at, GraphQL::Types::ISO8601DateTime
    field :ended_at, GraphQL::Types::ISO8601DateTime
    field :recordings, [ MediaFileType ], null: false, description: "In order. Usually one; more if the teacher's page was reloaded."

    def recordings = dataload_association(:recordings)
  end
end
