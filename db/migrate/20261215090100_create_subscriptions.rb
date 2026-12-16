class CreateSubscriptions < ActiveRecord::Migration[8.1]
  def change
    # What one teacher bought: the plan, and its limits and price copied at
    # purchase. One live (active or past_due) subscription per teacher.
    create_table :subscriptions do |t|
      t.references :teacher, null: false, foreign_key: { to_table: :users }
      t.references :plan, null: false, foreign_key: true
      t.string :status, null: false, default: "active"
      t.integer :seat_count
      t.integer :max_cohorts
      t.integer :max_activities_per_chapter
      t.integer :max_chapters_per_cohort
      t.integer :price_paise, null: false, default: 0
      t.string :currency, null: false, default: "INR"
      t.datetime :current_period_start
      t.datetime :current_period_end
      t.boolean :cancel_at_period_end, null: false, default: false
      t.string :razorpay_subscription_id
      t.timestamps

      t.index :teacher_id, unique: true, where: "status IN ('active', 'past_due')",
                           name: "index_subscriptions_one_live_per_teacher"
      t.index :razorpay_subscription_id, unique: true
    end

    # Every existing teacher starts on Free, with Free's limits copied in.
    reversible do |direction|
      direction.up do
        execute <<~SQL.squish
          INSERT INTO subscriptions (teacher_id, plan_id, status, seat_count, max_cohorts,
                                     max_activities_per_chapter, max_chapters_per_cohort, price_paise, currency, created_at, updated_at)
          SELECT users.id, plans.id, 'active', plans.seat_count, plans.max_cohorts,
                 plans.max_activities_per_chapter, plans.max_chapters_per_cohort, plans.price_paise, plans.currency, NOW(), NOW()
          FROM users CROSS JOIN plans
          WHERE users.type = 'Teacher' AND plans.key = 'free'
        SQL
      end
    end
  end
end
