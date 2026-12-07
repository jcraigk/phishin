require "rails_helper"

RSpec.describe LoudnessReport do
  subject(:report) { described_class.call }

  def measured_show(date, lufs:, peak: -6.0, max_st: nil, tracks: 2)
    show = create(:show, date:)
    Array.new(tracks) do |i|
      create(:track, show:, position: i + 1, duration: 300_000, loudness_lufs: lufs,
                     true_peak_db: peak, max_short_term_lufs: max_st || lufs + 3)
    end
    show
  end

  describe ".combined_lufs" do
    it "returns the level of equal-length tracks at the same loudness" do
      expect(described_class.combined_lufs([ [ 100, -20.0 ], [ 100, -20.0 ] ])).to eq(-20.0)
    end

    it "averages power rather than decibels" do
      expect(described_class.combined_lufs([ [ 100, -20.0 ], [ 100, -30.0 ] ])).to eq(-22.6)
    end

    it "weights by duration" do
      expect(described_class.combined_lufs([ [ 900, -20.0 ], [ 100, -40.0 ] ])).to eq(-20.5)
    end
  end

  describe ".lossless_gain_db" do
    it "rounds a boost down to whole 1.5 dB steps" do
      expect(described_class.lossless_gain_db(8.0, -20.0)).to eq(7.5)
    end

    it "caps a boost at the true peak ceiling" do
      expect(described_class.lossless_gain_db(12.0, -5.0)).to eq(3.0)
    end

    it "allows a cut regardless of peak" do
      expect(described_class.lossless_gain_db(-7.0, -0.1)).to eq(-6.0)
    end

    it "returns zero when the peak already sits at the ceiling" do
      expect(described_class.lossless_gain_db(9.0, -0.5)).to eq(0.0)
    end

    it "never turns a quiet show down when its peak is already over the ceiling" do
      expect(described_class.lossless_gain_db(3.3, 2.3).to_s).to eq("0.0")
    end

    it "returns positive zero for a cut smaller than one step" do
      expect(described_class.lossless_gain_db(-1.0, -3.0).to_s).to eq("0.0")
    end
  end

  context "with a library of measured shows" do
    before do
      measured_show("1997-11-22", lufs: -16.0)
      measured_show("1998-11-02", lufs: -17.0)
      measured_show("1999-12-31", lufs: -18.0)
      measured_show("1985-11-14", lufs: -27.0, peak: -6.0)
      measured_show("1991-07-12", lufs: -9.0)
    end

    it "uses the median show as the reference" do
      expect(report.reference_lufs).to eq(-17.0)
    end

    it "flags quiet and loud shows only" do
      expect(report.shows.select(&:flagged?).map { it.date.to_s }).to eq(%w[1985-11-14 1991-07-12])
    end

    it "suggests the gain needed to reach the reference" do
      expect(report.shows.first.wanted_gain_db).to eq(10.0)
    end

    it "limits the lossless gain to the available headroom" do
      expect(report.shows.first.lossless_gain_db).to eq(4.5)
    end

    it "counts measured tracks against tracks with audio" do
      expect(report.shows.first).to have_attributes(tracks_measured: 2, tracks_total: 2)
    end

    it "uses a given reference instead of the median" do
      show = Show.find_by(date: "1985-11-14")
      given = described_class.call(show_ids: [ show.id ], reference_lufs: -20.0)
      expect([ given.reference_lufs, given.shows.map(&:deviation_lu) ]).to eq([ -20.0, [ -7.0 ] ])
    end
  end

  context "with a track that bursts above its show" do
    before do
      show = measured_show("1993-05-05", lufs: -20.0)
      create(:track, show:, position: 3, duration: 60_000, loudness_lufs: -24.0,
                     true_peak_db: -1.0, max_short_term_lufs: -8.0, title: "Amazing Grace")
    end

    it "flags the burst" do
      expect(report.tracks.select(&:flagged?).map(&:title)).to eq([ "Amazing Grace" ])
    end

    it "measures the burst against the show loudness" do
      expect(report.tracks.last.burst_lu).to eq(12.2)
    end
  end

  context "when scoped to specific shows" do
    subject(:report) { described_class.call(show_ids: [ quiet.id ]) }

    let!(:quiet) { measured_show("1985-11-14", lufs: -27.0) }

    before do
      measured_show("1997-11-22", lufs: -16.0)
      measured_show("1999-12-31", lufs: -18.0)
    end

    it "still compares against the whole library" do
      expect(report.reference_lufs).to eq(-18.0)
    end

    it "returns only the selected shows" do
      expect(report.shows.map(&:date)).to eq([ quiet.date ])
    end
  end

  context "with nothing measured" do
    before { create(:track) }

    it "returns no reference" do
      expect(report.reference_lufs).to be_nil
    end
  end
end
