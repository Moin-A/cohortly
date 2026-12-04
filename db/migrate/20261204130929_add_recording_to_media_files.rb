class AddRecordingToMediaFiles < ActiveRecord::Migration[8.1]
  def change
    add_column :media_files, :upload_id, :string
    add_column :media_files, :content_type, :string
  end
end
