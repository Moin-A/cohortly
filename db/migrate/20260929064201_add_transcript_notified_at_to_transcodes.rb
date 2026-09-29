class AddTranscriptNotifiedAtToTranscodes < ActiveRecord::Migration[8.1]
  def change
    add_column :transcodes, :transcript_notified_at, :datetime
  end
end
