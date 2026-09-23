class AddFocusToMediaFiles < ActiveRecord::Migration[8.1]
  def change
    # Normalized focal point in -1.0..1.0, 0.0 = center (Mastodon convention).
    add_column :media_files, :focus_x, :float, null: false, default: 0.0
    add_column :media_files, :focus_y, :float, null: false, default: 0.0
  end
end
