class AddLoudnessGainToTracks < ActiveRecord::Migration[8.1]
  def change
    add_column :tracks, :loudness_gain_db, :float
    add_column :tracks, :loudness_gain_method, :string
  end
end
