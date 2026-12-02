class AddColorsToMediaFiles < ActiveRecord::Migration[8.1]
  def change
    add_column :media_files, :background_color, :string
  end
end
