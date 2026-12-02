class AddBlurhashToMediaFiles < ActiveRecord::Migration[8.1]
  def change
    add_column :media_files, :blurhash, :string
  end
end
