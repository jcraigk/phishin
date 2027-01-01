require "rails_helper"

RSpec.describe Admin::StagingTitler do
  let(:show) { create(:show, date: "2024-07-19") }
  let!(:buried) { create(:song, title: "Buried Alive") }
  let!(:mikes) { create(:song, title: "Mike's Song") }
  let(:setlist) do
    [
      { artistid: 1, position: 1, song: "Buried Alive", set: "1", venue: "V", city: "C" },
      { artistid: 1, position: 2, song: "Mike's Song", set: "2", venue: "V", city: "C" }
    ]
  end
  let(:response) { instance_double(Typhoeus::Response, body: { data: setlist }.to_json) }

  before { allow(Typhoeus).to receive(:get).and_return(response) }

  def sources(*names)
    names.each_with_index.map { |name, i| build(:staged_source, show:, position: i + 1, filename: name) }
  end

  it "assigns the setlist by position when the counts match" do
    result = described_class.call(show:, sources: sources("d1t01.flac", "d1t02.flac"))
    expect(result).to eq([
      { title: "Buried Alive", set: "1", song_ids: [ buried.id ] },
      { title: "Mike's Song", set: "2", song_ids: [ mikes.id ] }
    ])
  end

  it "matches on filename when the counts differ" do
    result = described_class.call(show:, sources: sources("I 01 Buried Alive.flac", "d1t02.flac", "d1t03.flac"))
    expect(result.first).to eq({ title: "Buried Alive", set: "1", song_ids: [ buried.id ] })
  end

  it "falls back to the filename when nothing matches" do
    result = described_class.call(show:, sources: sources("ph2024_d1t01.flac", "x.flac", "y.flac"))
    expect(result.first).to eq({ title: "ph2024_d1t01", set: "1", song_ids: [] })
  end

  context "with taper notes naming files the setlist cannot place" do
    let(:notes) { "SET I\n01) Tuning\n02) Buried Alive\n\nSET II\n03) Mike's Song\n04) Encore Break" }
    let(:names) { %w[ph2024t01.flac ph2024t02.flac ph2024t03.flac ph2024t04.flac] }

    before do
      allow(Admin::TaperNotesAiTracklist).to receive(:call).and_return(
        "ph2024t01.flac" => "Tuning", "ph2024t02.flac" => "Buried Alive",
        "ph2024t03.flac" => "mike's song", "ph2024t04.flac" => "Encore Break"
      )
    end

    it "labels each file from the notes, taking set and song from the setlist" do
      result = described_class.call(show:, sources: sources(*names), notes:)
      expect(result).to eq([
        { title: "Tuning", set: "1", song_ids: [] },
        { title: "Buried Alive", set: "1", song_ids: [ buried.id ] },
        { title: "Mike's Song", set: "2", song_ids: [ mikes.id ] },
        { title: "Encore Break", set: "2", song_ids: [] }
      ])
    end

    it "matches a notes title to a catalog song when the setlist lacks it" do
      banter = create(:song, title: "Banter")
      allow(Admin::TaperNotesAiTracklist).to receive(:call).and_return("ph2024t01.flac" => "banter")
      result = described_class.call(show:, sources: sources(*names), notes:)
      expect(result.first).to eq({ title: "Banter", set: "1", song_ids: [ banter.id ] })
    end
  end

  it "falls back to filenames when Phish.net has no setlist" do
    allow(Typhoeus).to receive(:get).and_return(instance_double(Typhoeus::Response, body: { data: [] }.to_json))
    result = described_class.call(show:, sources: sources("a.flac"))
    expect(result).to eq([ { title: "a", set: "1", song_ids: [] } ])
  end

  it "matches a notes title that differs only in punctuation or an ampersand" do
    song = create(:song, title: "Split Open and Melt")
    allow(Admin::TaperNotesAiTracklist).to receive(:call).and_return("ph2024t01.flac" => "Split Open & Melt")
    result = described_class.call(show:, sources: sources("ph2024t01.flac"), notes: "1. Split Open & Melt")
    expect(result.first).to eq({ title: "Split Open and Melt", set: "1", song_ids: [ song.id ] })
  end

  context "with titles in the file tags" do
    def titled(titles, names: nil)
      names ||= titles.each_index.map { format("show.t%02d.flac", it + 1) }
      described_class.call(show:, sources: sources(*names), tags: titles.map { { "title" => it }.compact })
    end

    def setlist_of(sets)
      position = 0
      sets.flat_map do |set, songs|
        songs.map { { artistid: 1, position: position += 1, song: it, set:, venue: "V", city: "C" } }
      end
    end

    def phish_played(sets)
      body = { data: setlist_of(sets) }.to_json
      allow(Typhoeus).to receive(:get).and_return(instance_double(Typhoeus::Response, body:))
    end

    context "when the tape has intros and breaks the setlist lacks" do
      let(:set1) { [ "Stash", "Buried Alive", "AC/DC Bag", "Dinner and a Movie", "Fuego", "Letting Go", "Divided Sky", "Wolfman's Brother" ] }
      let(:set2) { [ "Sigma Oasis", "Simple", "Ruby Waves", "Pillow Jets", "Tube", "What's the Use?", "Split Open and Melt" ] }
      let(:encore) { [ "The Moma Dance", "Prince Caspian" ] }
      let(:setlist) { setlist_of("1" => set1, "2" => set2, "e" => encore) }
      let(:tags) do
        [
          "Intro", "Stash", "Buried Alive", "AC/DC Bag", "Dinner and a Movie>", "Fuego", "Letting Go", "Divided Sky",
          "Wolfman’s Brother", "Outro", "Intro", "Sigma Oasis>", "Simple>", "Ruby Waves", "Pillow Jets", "Tube",
          "What’s the Use", "Split Open and Melt", "Encore Break", "The Moma Dance", "Prince Caspian", "Outro"
        ]
      end
      let(:result) { titled(tags) }

      before do
        (set1 + set2 + encore + %w[Intro Outro] - [ "Buried Alive" ]).each { create(:song, title: it) }
      end

      it "titles every track from its own tag, using the catalog spelling" do
        expect(result.pluck(:title)).to eq(
          [ "Intro", *set1, "Outro", "Intro", *set2, "Encore Break", *encore, "Outro" ]
        )
      end

      it "puts each track in its set" do
        expect(result.pluck(:set)).to eq([ "1" ] * 10 + [ "2" ] * 9 + [ "E" ] * 3)
      end

      it "finds a song for all but the encore break" do
        expect(result.select { it[:song_ids].empty? }.pluck(:title)).to eq([ "Encore Break" ])
      end
    end

    it "prefers tags over position when the counts happen to match" do
      expect(titled([ "Mike's Song", "Buried Alive" ]).pluck(:title)).to eq([ "Mike's Song", "Buried Alive" ])
    end

    it "gives a song played twice each of its sets in turn" do
      tweezer = create(:song, title: "Tweezer")
      phish_played("1" => [ "Tweezer", "Buried Alive" ], "2" => [ "Mike's Song", "Tweezer" ])
      result = titled([ "Tweezer", "Buried Alive", "Mike's Song", "Tweezer" ])
      expect(result.values_at(0, 3)).to eq([
        { title: "Tweezer", set: "1", song_ids: [ tweezer.id ] }, { title: "Tweezer", set: "2", song_ids: [ tweezer.id ] }
      ])
    end

    it "gives a song tagged by its nickname its set from the setlist" do
      zarathustra = create(:song, title: "Also Sprach Zarathustra", alias: "2001")
      phish_played("1" => [ "Buried Alive" ], "e" => [ "Also Sprach Zarathustra", "Mike's Song" ])
      expect(titled([ "Buried Alive", "Encore Break", "2001 >", "Mike's Song" ])[2])
        .to eq({ title: "Also Sprach Zarathustra", set: "E", song_ids: [ zarathustra.id ] })
    end

    it "matches a shortened title to the setlist" do
      santos = create(:song, title: "Say It to Me S.A.N.T.O.S.")
      phish_played("1" => [ "Buried Alive" ], "e" => [ "Say It to Me S.A.N.T.O.S." ])
      expect(titled([ "Buried Alive", "Encore Break", "S.A.N.T.O.S." ]).last)
        .to eq({ title: "Say It to Me S.A.N.T.O.S.", set: "E", song_ids: [ santos.id ] })
    end

    it "does not match a shortened title that fits two songs or only part of a word" do
      phish_played("1" => [ "Mike's Song", "Mike's Groove", "Buried Alive" ])
      expect(titled([ "Mike's", "Mystery Jam", "Live", "Outro" ]).pluck(:song_ids)).to all(be_empty)
    end

    it "matches a song by its alias" do
      yem = create(:song, title: "You Enjoy Myself", alias: "YEM")
      expect(titled([ "YEM" ]).first).to include(title: "You Enjoy Myself", song_ids: [ yem.id ])
    end

    it "falls back to the filename for a file whose tag says nothing" do
      result = titled([ "Buried Alive", "Track 02", "", "show.t04", nil ])
      expect(result.pluck(:title)).to eq([ "Buried Alive", "show.t02", "show.t03", "show.t04", "show.t05" ])
    end

    it "accepts a title that is a number" do
      song = create(:song, title: "555")
      expect(titled([ "555", "Buried Alive" ]).first).to include(title: "555", song_ids: [ song.id ])
    end

    it "ignores tags that give every file the same title" do
      expect(titled([ "Phish 2024-07-19" ] * 3).pluck(:title)).to eq(%w[show.t01 show.t02 show.t03])
    end

    [ "Mystery Jam >", "Mystery Jam ->" ].each do |written|
      it "keeps an unknown title without the segue mark in #{written.inspect}" do
        expect(titled([ written, "Buried Alive" ]).first).to eq({ title: "Mystery Jam", set: "1", song_ids: [] })
      end
    end

    it "ignores a tag with no letters or digits" do
      expect(titled([ ">", "Buried Alive", "Mike's Song" ]).first[:title]).to eq("show.t01")
    end

    [ "%02d Buried Alive", "%02d. Buried Alive", "%d - Buried Alive", "d1t%02d Buried Alive" ].each do |pattern|
      it "sees past the track number in #{pattern.inspect}" do
        expect(titled([ format(pattern, 1), "Mystery Jam", "Mike's Song" ]).first)
          .to eq({ title: "Buried Alive", set: "1", song_ids: [ buried.id ] })
      end
    end

    it "keeps a number that belongs to the song" do
      days = create(:song, title: "46 Days")
      expect(titled([ "46 Days", "Mystery Jam", "Buried Alive" ]).first).to include(title: "46 Days", song_ids: [ days.id ])
    end

    [ [ "d1t01", "d1t02" ], [ "Phish 7/19/24 t01", "Phish 7/19/24 t02" ], [ nil, "Mike's Song" ] ].each do |tags|
      it "still titles by position when the counts match and the tags are #{tags.inspect}" do
        expect(titled(tags)).to eq([
          { title: "Buried Alive", set: "1", song_ids: [ buried.id ] },
          { title: "Mike's Song", set: "2", song_ids: [ mikes.id ] }
        ])
      end
    end

    it "prefers the notes when none of the tags name a song" do
      allow(Admin::TaperNotesAiTracklist).to receive(:call).and_return("x.t01.flac" => "Buried Alive")
      result = described_class.call(show:, sources: sources("x.t01.flac"), notes: "1. Buried Alive", tags: [ { "title" => "d1t01" } ])
      expect(result.first[:title]).to eq("Buried Alive")
    end

    it "leaves unknown tracks before the first match in set 1" do
      expect(titled([ "Mystery Jam", "Soundboard Hum", "Mike's Song" ]).pluck(:set)).to eq(%w[1 1 2])
    end
  end
end
