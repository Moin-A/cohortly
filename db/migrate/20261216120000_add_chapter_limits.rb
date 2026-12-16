class AddChapterLimits < ActiveRecord::Migration[8.1]
  # Activities are now limited per chapter instead of per cohort, and chapters
  # per cohort: 3 of each on Free, no cap (null) on Monthly and Yearly.
  #
  # max_activities_per_cohort stays for now, unused: the version still running
  # while this deploys reads it. Drop it in a later release.
  def change
    %i[plans subscriptions].each do |table|
      add_column table, :max_activities_per_chapter, :integer
      add_column table, :max_chapters_per_cohort, :integer
    end

    reversible do |direction|
      direction.up do
        execute "UPDATE plans SET max_activities_per_chapter = 3, max_chapters_per_cohort = 3 WHERE key = 'free'"
        execute <<~SQL.squish
          UPDATE subscriptions SET max_activities_per_chapter = 3, max_chapters_per_cohort = 3
          FROM plans WHERE plans.id = subscriptions.plan_id AND plans.key = 'free'
        SQL
      end
    end
  end
end
