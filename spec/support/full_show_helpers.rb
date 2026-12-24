module FullShowHelpers
  def self.included(base)
    base.let(:song) { create(:song, title: "Tweezer") }
    base.let(:tour) { create(:tour) }
  end

  def attach_blob(record, name)
    blob = ActiveStorage::Blob.create!(
      key: SecureRandom.hex, filename: name, byte_size: 1, checksum: "x", service_name: "test"
    )
    ActiveStorage::Attachment.insert!(
      { name:, record_type: record.class.name, record_id: record.id, blob_id: blob.id }
    )
    blob
  end

  def attach_cover_art(show)
    blob = attach_blob(show, "cover_art")
    [ 256, 40 ].each do |size|
      variation = ActiveStorage::Variation.new(resize_to_limit: [ size, size ])
      attach_blob(blob.variant_records.create!(variation_digest: variation.digest), "image")
    end
  end

  def create_venue
    venue = create(:venue)
    attach_blob(venue, "map_snapshot")
    create(:venue_rename, venue:)
    venue
  end

  def create_full_track(show, position)
    track = create(:track, show:, position:, songs: [ song, create(:song) ])
    %w[mp3_audio png_waveform].each { attach_blob(track, it) }
    create(:track_tag, track:, tag: create(:tag))
  end

  def create_full_show(date, tracks_count: 2)
    show = create(:show, date:, tour:, venue: create_venue)
    attach_cover_art(show)
    %w[album_cover album_zip].each { attach_blob(show, it) }
    create(:show_tag, show:, tag: create(:tag))
    tracks_count.times { create_full_track(show, it + 1) }
  end

  def create_playlist(slug, playlist_tracks)
    Playlist.create!(
      name: slug, slug:, published: true, user: create(:user),
      playlist_tracks_attributes: playlist_tracks.map.with_index(1) { |track, position| { track:, position: } }
    )
  end
end
