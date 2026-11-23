class AddLoudnessToTracks < ActiveRecord::Migration[8.1]
  def change
    add_column :tracks, :loudness_lufs, :float
    add_column :tracks, :loudness_range_lu, :float
    add_column :tracks, :true_peak_db, :float
    add_column :tracks, :max_short_term_lufs, :float
  end
end
