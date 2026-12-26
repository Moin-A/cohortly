class AddPublishedInstructionsToAssignments < ActiveRecord::Migration[8.1]
  def up
    add_column :assignments, :published_instructions, :text
    execute "UPDATE assignments SET published_instructions = instructions, instructions = NULL"
  end

  def down
    execute "UPDATE assignments SET instructions = COALESCE(instructions, published_instructions)"
    remove_column :assignments, :published_instructions
  end
end
