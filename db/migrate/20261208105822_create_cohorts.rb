class CreateCohorts < ActiveRecord::Migration[8.1]
  def change
    create_table :cohorts do |t|
      t.references :teacher, null: false, foreign_key: { to_table: :users }
      t.string :title, null: false
      t.datetime :starts_at
      t.datetime :ends_at

      t.timestamps
    end
  end
end
