require "rails_helper"

RSpec.describe LoudnessPlan do
  subject(:plan) { described_class.call(LoudnessReport.call).index_by { it.date.to_s } }

  def measured_show(date, lufs:, peak: -6.0, tracks: 2)
    show = create(:show, date:)
    Array.new(tracks) do |i|
      create(:track, show:, position: i + 1, duration: 300_000, loudness_lufs: lufs, true_peak_db: peak)
    end
    show
  end

  before do
    6.times { |i| measured_show(Date.new(1997, 11, 20 + i), lufs: -17.0) }
    measured_show("1990-12-02", lufs: -9.0, peak: 0.2)
    measured_show("1985-11-14", lufs: -27.0, peak: -20.0)
    measured_show("1991-07-11", lufs: -27.0, peak: -0.5)
    measured_show("1993-03-24", lufs: -20.5, peak: -3.0)
    measured_show("1995-10-05", lufs: -20.5, peak: -0.5)
  end

  it "cuts a loud show losslessly in whole steps" do
    expect(plan["1990-12-02"]).to have_attributes(gain_db: -7.5, method: :lossless)
  end

  it "boosts a quiet show losslessly when its peaks leave room" do
    expect(plan["1985-11-14"]).to have_attributes(gain_db: 9.0, method: :lossless)
  end

  it "boosts a quiet show through the limiter when it is 4+ LU down and peak-bound" do
    expect(plan["1991-07-11"]).to have_attributes(gain_db: 10.0, method: :limiter)
  end

  it "gives a 3 to 4 LU quiet show only the lossless boost its headroom allows" do
    expect(plan["1993-03-24"]).to have_attributes(gain_db: 1.5, method: :lossless)
  end

  it "leaves a 3 to 4 LU quiet show alone when it has no headroom" do
    expect(plan).not_to have_key("1995-10-05")
  end

  it "leaves shows near the median alone" do
    expect(plan.keys).to eq(%w[1985-11-14 1990-12-02 1991-07-11 1993-03-24])
  end

  it "skips shows that were already adjusted" do
    Show.find_by(date: "1990-12-02").tracks.first.update_columns(loudness_gain_db: -7.5)
    expect(plan).not_to have_key("1990-12-02")
  end

  it "skips shows with unmeasured tracks" do
    create(:track, show: Show.find_by(date: "1985-11-14"), position: 3, duration: 300_000)
    expect(plan).not_to have_key("1985-11-14")
  end

  describe ".fix_for" do
    def row(deviation_lu:, lossless_gain_db:)
      LoudnessReport::ShowRow.new(
        show_id: 1, date: Date.new(1995, 1, 1), lufs: -16.7 + deviation_lu, true_peak_db: -0.5,
        deviation_lu:, wanted_gain_db: -deviation_lu, lossless_gain_db:, tracks_measured: 2, tracks_total: 2
      )
    end

    it "cuts a loud show losslessly" do
      expect(described_class.fix_for(row(deviation_lu: 4.0, lossless_gain_db: -3.0))).to eq([ -3.0, :lossless ])
    end

    it "boosts a 4+ LU quiet show with no headroom through the limiter" do
      expect(described_class.fix_for(row(deviation_lu: -5.0, lossless_gain_db: 0.0))).to eq([ 5.0, :limiter ])
    end

    it "offers nothing for a 3 to 4 LU quiet show with no headroom" do
      expect(described_class.fix_for(row(deviation_lu: -3.5, lossless_gain_db: 0.0))).to be_nil
    end

    it "offers the partial lossless boost a 3 to 4 LU quiet show has room for" do
      expect(described_class.fix_for(row(deviation_lu: -3.5, lossless_gain_db: 1.5))).to eq([ 1.5, :lossless ])
    end
  end
end
