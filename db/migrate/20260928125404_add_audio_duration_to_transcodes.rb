class AddAudioDurationToTranscodes < ActiveRecord::Migration[8.1]
  def change
    add_column :transcodes, :audio_duration, :float
  end
end
