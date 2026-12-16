class AddPriceAndSeatsToCohorts < ActiveRecord::Migration[8.1]
  def change
    # What a student pays to join (0 is free), and how many can. A cohort
    # with no capacity yet isn't open to new students.
    add_column :cohorts, :price_paise, :integer, null: false, default: 0
    add_column :cohorts, :currency, :string, null: false, default: "INR"
    add_column :cohorts, :capacity, :integer

    # Whether the plan lets a teacher charge for a cohort: not on Free.
    add_column :plans, :paid_cohorts, :boolean, null: false, default: false
    add_column :subscriptions, :paid_cohorts, :boolean, null: false, default: false

    reversible do |direction|
      direction.up do
        execute "UPDATE plans SET paid_cohorts = TRUE WHERE key IN ('monthly', 'yearly')"
        execute <<~SQL.squish
          UPDATE subscriptions SET paid_cohorts = plans.paid_cohorts
          FROM plans WHERE plans.id = subscriptions.plan_id
        SQL
      end
    end
  end
end
