# frozen_string_literal: true

class CreateChaptersAndActivities < ActiveRecord::Migration[8.1]
  def change
    create_table :chapters do |t|
      t.references :cohort, null: false, foreign_key: true, index: false
      t.string :title, null: false
      t.integer :position, null: false
      t.timestamps
    end
    add_index :chapters, %i[cohort_id position], unique: true

    create_table :activities do |t|
      t.references :chapter, null: false, foreign_key: true, index: false
      t.string :title, null: false
      t.integer :position, null: false
      t.references :activitable, polymorphic: true, null: false, index: { unique: true }
      t.timestamps
    end
    add_index :activities, %i[chapter_id position], unique: true

    create_table :lessons do |t|
      t.text :body
      t.integer :duration_minutes
      t.timestamps
    end

    create_table :assignments do |t|
      t.text :instructions
      t.datetime :due_at
      t.timestamps
    end

    create_table :quizzes do |t|
      t.datetime :opens_at
      t.integer :duration_minutes
      t.timestamps
    end

    add_column :live_sessions, :scheduled_start_at, :datetime
    add_column :live_sessions, :scheduled_end_at, :datetime
  end
end
