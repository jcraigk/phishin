require "rails_helper"

RSpec.describe SearchSuggestionsService do
  subject(:suggestions) { described_class.call(term:, scope:, audio_status:) }

  let(:scope) { "all" }
  let(:audio_status) { "any" }
  let(:titles) { suggestions.pluck(:title) }

  context "with a term shorter than two characters" do
    let(:term) { " a " }

    before { create(:song, title: "Axilla") }

    it "returns nothing" do
      expect(suggestions).to eq([])
    end
  end

  context "with songs that match in different places" do
    let(:term) { "gin" }

    before do
      create(:song, title: "Sweet Virginia", tracks_count: 90)
      create(:song, title: "Bathtub Gin", tracks_count: 50)
      create(:song, title: "Ginseng Sullivan", tracks_count: 10)
      create(:song, title: "Tweezer", tracks_count: 99)
    end

    it "ranks starts of titles, then starts of words, then matches anywhere" do
      expect(titles).to eq([ "Ginseng Sullivan", "Bathtub Gin", "Sweet Virginia" ])
    end
  end

  context "with songs that match equally well" do
    let(:term) { "twe" }

    before do
      create(:song, title: "Tweezer Reprise", tracks_count: 5)
      create(:song, title: "Tweezer", tracks_count: 9)
    end

    it "puts the most played first" do
      expect(titles).to eq([ "Tweezer", "Tweezer Reprise" ])
    end
  end

  context "with a song alias" do
    let(:term) { "yem" }

    before { create(:song, title: "You Enjoy Myself", alias: "YEM") }

    it "returns the song with its alias as the detail" do
      expect(suggestions).to eq([ { type: "song", title: "You Enjoy Myself", detail: "YEM", path: "/songs/you-enjoy-myself" } ])
    end
  end

  context "with wildcard characters in the term" do
    let(:term) { "%%" }

    before { create(:song, title: "Tweezer") }

    it "treats them as plain text" do
      expect(suggestions).to eq([])
    end
  end

  context "with a venue's former name" do
    let(:term) { "great w" }

    before do
      venue = create(:venue, name: "Xfinity Center", city: "Mansfield", state: "MA")
      create(:venue_rename, venue:, name: "Great Woods", renamed_on: "1986-06-01")
    end

    it "returns the venue and names the match" do
      expect(suggestions).to eq(
        [ { type: "venue", title: "Xfinity Center", detail: "Mansfield, MA (Great Woods)", path: "/venues/xfinity-center" } ]
      )
    end
  end

  context "with a venue's city" do
    let(:term) { "burling" }

    before { create(:venue, name: "Nectar's", city: "Burlington", state: "VT") }

    it "returns the venue" do
      expect(titles).to eq([ "Nectar's" ])
    end
  end

  context "with a tag name" do
    let(:term) { "jam" }

    before { create(:tag, name: "Jamcharts", tracks_count: 3) }

    it "links to the tag's tracks" do
      expect(suggestions).to eq([ { type: "tag", title: "Jamcharts", detail: nil, path: "/track-tags/jamcharts" } ])
    end
  end

  context "with a tag that is only on shows" do
    let(:term) { "jam" }

    before { create(:tag, name: "Jamcharts", shows_count: 3) }

    it "links to the tag's shows" do
      expect(suggestions.first[:path]).to eq("/show-tags/jamcharts")
    end
  end

  context "with playlists" do
    let(:term) { "best" }
    let!(:playlist) { create(:playlist, name: "Best of 1997", slug: "best-of-1997") }

    before { create(:playlist, name: "Best Drafts", published: false) }

    it "returns only published ones" do
      expect(suggestions).to eq(
        [ { type: "playlist", title: "Best of 1997", detail: "by #{playlist.user.username}", path: "/play/best-of-1997" } ]
      )
    end
  end

  context "with dates" do
    let(:venue) { create(:venue, name: "MSG", city: "New York", state: "NY") }

    before do
      %w[1994-12-31 1995-12-30 1995-12-31 1996-11-02].each { |date| create(:show, date:, venue:) }
      create(:show, date: "1995-12-29", venue:, published: false)
    end

    context "with a full date" do
      let(:term) { "12/31/95" }

      it "returns that show first, then the same day in other years" do
        expect(titles).to eq(%w[1995-12-31 1994-12-31])
      end

      it "describes and links to the show" do
        expect(suggestions.first).to eq(type: "show", title: "1995-12-31", detail: "MSG, New York, NY", path: "/1995-12-31")
      end
    end

    context "with a month and day" do
      let(:term) { "dec 31" }

      it "returns that day in every year" do
        expect(titles).to eq(%w[1995-12-31 1994-12-31])
      end
    end

    context "with a partly typed date" do
      let(:term) { "1995-12" }

      it "returns published shows in that month in order" do
        expect(titles).to eq(%w[1995-12-30 1995-12-31])
      end
    end

    context "with an impossible date" do
      let(:term) { "1995-13-45" }

      it "returns nothing" do
        expect(suggestions).to eq([])
      end
    end
  end

  context "when hiding missing audio" do
    let(:term) { "twe" }
    let(:audio_status) { "complete_or_partial" }

    before do
      create(:song, title: "Tweezer", tracks_with_audio_count: 1)
      create(:song, title: "Tweedle")
      create(:venue, name: "Tweeter Center", shows_with_audio_count: 1)
      create(:venue, name: "Twelve Oaks")
    end

    it "leaves out songs and venues without audio" do
      expect(titles).to eq([ "Tweezer", "Tweeter Center" ])
    end
  end

  context "with a date when hiding missing audio" do
    let(:term) { "1983-12" }
    let(:audio_status) { "complete_or_partial" }

    before do
      create(:show, date: "1983-12-02")
      create(:show, date: "1983-12-03", audio_status: "missing")
    end

    it "leaves out shows without audio" do
      expect(titles).to eq([ "1983-12-02" ])
    end
  end

  context "with more matches than fit" do
    let(:term) { "song" }

    before do
      create_list(:song, 10)
      create(:venue, name: "Song House")
    end

    it "caps each type when suggesting everything" do
      expect(suggestions.pluck(:type).tally).to eq("song" => 5, "venue" => 1)
    end

    context "with a single scope" do
      let(:scope) { "songs" }

      it "returns more of that type and nothing else" do
        expect(suggestions.pluck(:type).tally).to eq("song" => 8)
      end
    end

    context "with a scope that has no pages to suggest" do
      let(:scope) { "tracks" }

      it "returns nothing" do
        expect(suggestions).to eq([])
      end
    end
  end
end
