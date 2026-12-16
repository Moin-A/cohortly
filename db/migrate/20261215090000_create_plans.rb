class CreatePlans < ActiveRecord::Migration[8.1]
  # The three plans as first launched. Plan.seed! holds the same rows for
  # databases built from schema.rb (tests, db:setup), which skips this data.
  PLANS = [
    { key: "free", name: "Free", interval: "none", price_paise: 0,
      seat_count: 20, max_cohorts: 1, max_activities_per_chapter: 3, max_chapters_per_cohort: 3 },
    { key: "monthly", name: "Monthly", interval: "month", price_paise: 2_000_00,
      seat_count: 40, max_cohorts: nil, max_activities_per_chapter: nil, max_chapters_per_cohort: nil },
    { key: "yearly", name: "Yearly", interval: "year", price_paise: 22_000_00,
      seat_count: 50, max_cohorts: nil, max_activities_per_chapter: nil, max_chapters_per_cohort: nil }
  ].freeze

  def change
    # The price list. Limits are copied onto each subscription when it's
    # bought, so editing a plan never changes what existing teachers have.
    # A null limit means no cap.
    create_table :plans do |t|
      t.string :key, null: false
      t.string :name, null: false
      t.string :interval, null: false
      t.integer :price_paise, null: false, default: 0
      t.string :currency, null: false, default: "INR"
      t.integer :seat_count
      t.integer :max_cohorts
      t.integer :max_activities_per_chapter
      t.integer :max_chapters_per_cohort
      t.string :razorpay_plan_id
      t.boolean :active, null: false, default: true
      t.timestamps

      t.index :key, unique: true
    end

    reversible do |direction|
      direction.up do
        columns = PLANS.first.keys + %i[created_at updated_at]
        rows = PLANS.map do |plan|
          values = (plan.values + [ Time.current, Time.current ]).map { |value| connection.quote(value) }
          "(#{values.join(', ')})"
        end
        execute "INSERT INTO plans (#{columns.join(', ')}) VALUES #{rows.join(', ')}"
      end
    end
  end
end
