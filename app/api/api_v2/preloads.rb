module ApiV2::Preloads
  COVER_ART = { cover_art_attachment: { blob: { variant_records: { image_attachment: :blob } } } }.freeze
  VENUE = [ :venue_renames, { map_snapshot_attachment: :blob } ].freeze
  SHOW = [
    :tour,
    { venue: VENUE },
    { album_cover_attachment: :blob },
    { album_zip_attachment: :blob },
    COVER_ART,
    { show_tags: :tag }
  ].freeze
  TRACK = [
    { mp3_audio_attachment: :blob },
    { png_waveform_attachment: :blob },
    { track_tags: :tag },
    :songs,
    :songs_tracks
  ].freeze
  SHOW_WITH_TRACKS = [ *SHOW, { tracks: TRACK } ].freeze
  TRACK_WITH_SHOW = [ *TRACK, { show: SHOW } ].freeze
  PLAYLIST = [ :user, { cover_art_track: { show: COVER_ART } } ].freeze
end
