# This file is auto-generated from the current state of the database. Instead
# of editing this file, please use the migrations feature of Active Record to
# incrementally modify your database, and then regenerate this schema definition.
#
# This file is the source Rails uses to define your schema when running `bin/rails
# db:schema:load`. When creating a new database, `bin/rails db:schema:load` tends to
# be faster and is potentially less error prone than running all of your
# migrations from scratch. Old migrations may fail to apply correctly if those
# migrations use external dependencies or application code.
#
# It's strongly recommended that you check this file into your version control system.

ActiveRecord::Schema[8.1].define(version: 2026_12_09_100000) do
  # These are extensions that must be enabled in order to support this database
  enable_extension "pg_catalog.plpgsql"

  create_table "accounts", force: :cascade do |t|
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.integer "user_id", null: false
    t.index [ "user_id" ], name: "index_accounts_on_user_id"
  end

  create_table "active_storage_attachments", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.datetime "created_at", null: false
    t.string "name", null: false
    t.bigint "record_id", null: false
    t.string "record_type", null: false
    t.index [ "blob_id" ], name: "index_active_storage_attachments_on_blob_id"
    t.index [ "record_type", "record_id", "name", "blob_id" ], name: "index_active_storage_attachments_uniqueness", unique: true
  end

  create_table "active_storage_blobs", force: :cascade do |t|
    t.bigint "byte_size", null: false
    t.string "checksum"
    t.string "content_type"
    t.datetime "created_at", null: false
    t.string "filename", null: false
    t.string "key", null: false
    t.text "metadata"
    t.string "service_name", null: false
    t.index [ "key" ], name: "index_active_storage_blobs_on_key", unique: true
  end

  create_table "active_storage_variant_records", force: :cascade do |t|
    t.bigint "blob_id", null: false
    t.string "variation_digest", null: false
    t.index [ "blob_id", "variation_digest" ], name: "index_active_storage_variant_records_uniqueness", unique: true
  end

  create_table "cohorts", force: :cascade do |t|
    t.bigint "account_id", null: false
    t.string "title", null: false
    t.datetime "starts_at"
    t.datetime "ends_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index [ "account_id" ], name: "index_cohorts_on_account_id"
  end

  create_table "live_session_participants", force: :cascade do |t|
    t.bigint "live_session_id", null: false
    t.bigint "user_id", null: false
    t.string "type", null: false
    t.string "cloudflare_session_id"
    t.string "track_names", default: [], null: false, array: true
    t.string "status", default: "connecting", null: false
    t.datetime "joined_at"
    t.datetime "left_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index [ "live_session_id", "user_id" ], name: "index_live_session_participants_on_live_session_id_and_user_id", unique: true
    t.index [ "live_session_id" ], name: "index_live_session_participants_on_live_session_id"
    t.index [ "live_session_id" ], name: "index_live_session_participants_one_teacher", unique: true, where: "((type)::text = 'LiveSessionParticipant::Teacher'::text)"
    t.index [ "user_id" ], name: "index_live_session_participants_on_user_id"
  end

  create_table "live_sessions", force: :cascade do |t|
    t.bigint "cohort_id", null: false
    t.string "status", default: "starting", null: false
    t.datetime "started_at"
    t.datetime "ended_at"
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index [ "cohort_id" ], name: "index_live_sessions_on_cohort_id"
    t.index [ "cohort_id" ], name: "index_live_sessions_one_active_per_cohort", unique: true, where: "((status)::text = ANY ((ARRAY['starting'::character varying, 'live'::character varying])::text[]))"
  end

  create_table "media", force: :cascade do |t|
    t.integer "account_id", null: false
    t.datetime "created_at", null: false
    t.datetime "updated_at", null: false
    t.index [ "account_id" ], name: "index_media_on_account_id"
  end

  create_table "media_files", force: :cascade do |t|
    t.string "background_color"
    t.string "blurhash"
    t.datetime "created_at", null: false
    t.bigint "current_transcode_id"
    t.text "description"
    t.float "duration"
    t.text "failure_reason"
    t.float "focus_x", default: 0.0, null: false
    t.float "focus_y", default: 0.0, null: false
    t.integer "height"
    t.string "hls_key"
    t.string "source_key"
    t.string "status", default: "ready", null: false
    t.datetime "updated_at", null: false
    t.integer "user_id"
    t.integer "width"
    t.index [ "current_transcode_id" ], name: "index_media_files_on_current_transcode_id"
    t.index [ "status" ], name: "index_media_files_on_status"
    t.index [ "user_id" ], name: "index_media_files_on_user_id"
  end

  create_table "transcode_chunks", force: :cascade do |t|
    t.integer "attempts", default: 0, null: false
    t.datetime "created_at", null: false
    t.float "duration_seconds", null: false
    t.text "error"
    t.datetime "finished_at"
    t.integer "index", null: false
    t.string "kind", null: false
    t.float "segment_durations", default: [], null: false, array: true
    t.float "start_seconds", null: false
    t.datetime "started_at"
    t.string "status", default: "pending", null: false
    t.bigint "transcode_id", null: false
    t.datetime "updated_at", null: false
    t.index [ "status" ], name: "index_transcode_chunks_on_status"
    t.index [ "transcode_id", "index" ], name: "index_transcode_chunks_on_transcode_id_and_index", unique: true
    t.index [ "transcode_id" ], name: "index_transcode_chunks_on_transcode_id"
  end

  create_table "transcodes", force: :cascade do |t|
    t.float "audio_duration"
    t.datetime "created_at", null: false
    t.float "duration"
    t.text "failure_reason"
    t.datetime "finished_at"
    t.boolean "has_audio"
    t.integer "height"
    t.bigint "media_file_id", null: false
    t.integer "pieces_done", default: 0, null: false
    t.integer "pieces_total", default: 0, null: false
    t.string "source_key", null: false
    t.datetime "started_at"
    t.string "status", default: "planning", null: false
    t.datetime "transcript_notified_at"
    t.datetime "updated_at", null: false
    t.integer "width"
    t.index [ "media_file_id" ], name: "index_transcodes_on_media_file_id"
    t.index [ "status" ], name: "index_transcodes_on_status"
  end

  create_table "users", force: :cascade do |t|
    t.datetime "confirmation_sent_at"
    t.string "confirmation_token"
    t.datetime "confirmed_at"
    t.datetime "created_at", null: false
    t.string "email", default: "", null: false
    t.string "encrypted_password", default: "", null: false
    t.datetime "remember_created_at"
    t.datetime "reset_password_sent_at"
    t.string "reset_password_token"
    t.string "unconfirmed_email"
    t.datetime "updated_at", null: false
    t.index [ "confirmation_token" ], name: "index_users_on_confirmation_token", unique: true
    t.index [ "email" ], name: "index_users_on_email", unique: true
    t.index [ "reset_password_token" ], name: "index_users_on_reset_password_token", unique: true
  end

  add_foreign_key "accounts", "users"
  add_foreign_key "active_storage_attachments", "active_storage_blobs", column: "blob_id"
  add_foreign_key "active_storage_variant_records", "active_storage_blobs", column: "blob_id"
  add_foreign_key "cohorts", "accounts"
  add_foreign_key "live_session_participants", "live_sessions", on_delete: :cascade
  add_foreign_key "live_session_participants", "users"
  add_foreign_key "live_sessions", "cohorts"
  add_foreign_key "media", "accounts"
  add_foreign_key "media_files", "transcodes", column: "current_transcode_id", on_delete: :nullify
  add_foreign_key "media_files", "users"
  add_foreign_key "transcode_chunks", "transcodes", on_delete: :cascade
  add_foreign_key "transcodes", "media_files"
end
