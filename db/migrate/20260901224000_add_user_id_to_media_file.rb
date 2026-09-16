class AddUserIdToMediaFile < ActiveRecord::Migration[8.1]
  def change
   add_reference :media_files, :user, null: true, foreign_key: true 
  end
end
