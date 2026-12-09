class CreateCohortsAndLiveSessions < ActiveRecord::Migration[8.1]
  def change
    create_table :cohorts do |t|
      t.references :account, null: false, foreign_key: true
      t.string :title, null: false
      t.datetime :starts_at
      t.datetime :ends_at
      t.timestamps
    end

    # One row per class. Describes the class only; every Cloudflare connection,
    # the teacher's included, is a live_session_participants row.
    create_table :live_sessions do |t|
      t.references :cohort, null: false, foreign_key: true
      t.string :status, null: false, default: "starting"
      t.datetime :started_at
      t.datetime :ended_at
      t.timestamps
    end
    add_index :live_sessions, :cohort_id, unique: true, where: "status IN ('starting', 'live')",
                                          name: "index_live_sessions_one_active_per_cohort"

    # One row per person per class (STI: Teacher or Student), created when that
    # person connects. The single source of truth for Cloudflare connections.
    create_table :live_session_participants do |t|
      t.references :live_session, null: false, foreign_key: { on_delete: :cascade }
      t.references :user, null: false, foreign_key: true
      t.string :type, null: false
      t.string :cloudflare_session_id
      t.string :track_names, array: true, null: false, default: []
      t.string :status, null: false, default: "connecting"
      t.datetime :joined_at
      t.datetime :left_at
      t.timestamps
    end
    add_index :live_session_participants, %i[live_session_id user_id], unique: true
    add_index :live_session_participants, :live_session_id, unique: true,
              where: "type = 'LiveSessionParticipant::Teacher'",
              name: "index_live_session_participants_one_teacher"
  end
end
