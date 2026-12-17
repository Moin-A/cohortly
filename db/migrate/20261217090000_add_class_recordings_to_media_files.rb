class AddClassRecordingsToMediaFiles < ActiveRecord::Migration[8.1]
  def change
    # Databases made from db/schema.rb already have these two.
    add_column :media_files, :upload_id, :string, if_not_exists: true
    add_column :media_files, :content_type, :string, if_not_exists: true
    add_reference :media_files, :live_session, foreign_key: { on_delete: :nullify }
  end
end
