class CreateTranscodes < ActiveRecord::Migration[8.1]
  def change
    create_table :transcodes do |t|
      t.references :media_file, null: false, foreign_key: true
      t.string :status, null: false, default: "planning"
      t.string :source_key, null: false
      t.float :duration
      t.integer :width
      t.integer :height
      t.boolean :has_audio
      t.integer :pieces_total, null: false, default: 0
      t.integer :pieces_done, null: false, default: 0
      t.text :failure_reason
      t.datetime :started_at
      t.datetime :finished_at
      t.timestamps
    end
    add_index :transcodes, :status

    create_table :transcode_chunks do |t|
      t.references :transcode, null: false, foreign_key: { on_delete: :cascade }
      t.integer :index, null: false
      t.string :kind, null: false
      t.float :start_seconds, null: false
      t.float :duration_seconds, null: false
      t.string :status, null: false, default: "pending"
      t.integer :attempts, null: false, default: 0
      t.float :segment_durations, array: true, null: false, default: []
      t.text :error
      t.datetime :started_at
      t.datetime :finished_at
      t.timestamps
    end
    add_index :transcode_chunks, %i[transcode_id index], unique: true
    add_index :transcode_chunks, :status

    # Existing rows (and all images/audio) are ready; videos switch to processing.
    add_column :media_files, :status, :string, null: false, default: "ready"
    add_column :media_files, :source_key, :string
    add_reference :media_files, :current_transcode, foreign_key: { to_table: :transcodes, on_delete: :nullify }
    add_column :media_files, :duration, :float
    add_column :media_files, :hls_key, :string
    add_column :media_files, :failure_reason, :text
    add_index :media_files, :status
  end
end
