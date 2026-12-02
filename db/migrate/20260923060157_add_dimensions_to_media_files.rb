class AddDimensionsToMediaFiles < ActiveRecord::Migration[8.1]
  def change
    add_column :media_files, :width, :integer
    add_column :media_files, :height, :integer
  end
end
