class CreateEnrollments < ActiveRecord::Migration[8.1]
  def change
    create_table :enrollments do |t|
      t.references :student, null: false, foreign_key: { to_table: :users }
      t.references :cohort, null: false, foreign_key: true
      t.string :status, null: false, default: "active"
      t.datetime :enrolled_at, null: false
      t.datetime :ended_at

      t.index [ :cohort_id, :student_id ], unique: true

      t.timestamps
    end
  end
end
