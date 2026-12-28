class Song < ApplicationRecord
  has_many :songs_tracks, dependent: :destroy
  has_many :tracks, through: :songs_tracks

  extend FriendlyId
  friendly_id :title, use: :slugged

  validates :title, presence: true, uniqueness: true
  validates :alias, uniqueness: true, allow_nil: true

  alias_attribute :name, :title

  def url
    "#{App.base_url}/songs/#{slug}"
  end

  include PgSearch::Model
  pg_search_scope(
    :kinda_matching,
    against: :title,
    using: {
      tsearch: {
        any_word: true,
        normalization: 16
      }
    }
  )

  scope :with_times_played, -> {
    plays = Track.played
                 .joins(:songs_tracks)
                 .group("songs_tracks.song_id")
                 .select("songs_tracks.song_id, COUNT(DISTINCT tracks.id) AS times_played")
    with(plays:)
      .joins("LEFT JOIN plays ON plays.song_id = songs.id")
      .select("songs.*, COALESCE(plays.times_played, 0) AS times_played")
  }
  scope :title_starting_with, lambda { |char|
    where("LOWER(title) SIMILAR TO ?", "#{char == '#' ? '[0-9]' : char.downcase}%")
  }

  def as_json # rubocop:disable Metrics/MethodLength
    {
      id:,
      slug:,
      title:,
      alias: self.alias,
      original:,
      artist:,
      lyrics:,
      tracks_count:,
      tracks_with_audio_count:,
      created_at: created_at.iso8601,
      updated_at: updated_at.iso8601
    }
  end

  def as_json_api # rubocop:disable Metrics/MethodLength
    {
      id:,
      slug:,
      title:,
      alias: self.alias,
      original:,
      artist:,
      lyrics:,
      tracks_count:,
      tracks_with_audio_count:,
      created_at: created_at.iso8601,
      updated_at: updated_at.iso8601,
      tracks: tracks.select { it.show.published }.map(&:as_json_api)
    }
  end
end
