class AddStatusAndJoinLinksToCohorts < ActiveRecord::Migration[8.1]
  def change
    # draft until the teacher submits it, then published.
    add_column :cohorts, :status, :string, null: false, default: "draft"

    # The link a teacher shares, /join/:token. One per cohort.
    create_table :join_links do |t|
      t.references :cohort, null: false, foreign_key: true, index: { unique: true }
      t.string :token, null: false, index: { unique: true }
      t.boolean :active, null: false, default: true
      t.timestamps
    end
  end
end
