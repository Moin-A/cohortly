# frozen_string_literal: true

class AddDescriptionToCohorts < ActiveRecord::Migration[8.1]
  def change
    add_column :cohorts, :description, :text
  end
end
