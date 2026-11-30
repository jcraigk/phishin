require "rails_helper"

RSpec.describe LoudnessSchedule do
  subject(:entries) { described_class.call(sized, start_date: Date.new(2026, 12, 1), daily_bytes: 100) }

  def adjustment(date, gain_db, method)
    LoudnessPlan::Adjustment.new(show_id: 1, date: Date.parse(date), deviation_lu: -gain_db, gain_db:, method:)
  end

  let(:sized) do
    [
      [ adjustment("1991-07-11", 13.3, :limiter), 60 ],
      [ adjustment("1985-11-14", 3.0, :lossless), 40 ],
      [ adjustment("1997-07-23", -3.0, :lossless), 70 ],
      [ adjustment("1990-12-02", -7.5, :lossless), 50 ]
    ]
  end

  it "runs cuts first, then lossless boosts, then limiter boosts" do
    expect(entries.map { it.adjustment.date.to_s }).to eq(%w[1990-12-02 1997-07-23 1985-11-14 1991-07-11])
  end

  it "packs whole shows into days within the daily budget" do
    expect(entries.map { it.day.day }).to eq([ 1, 2, 3, 3 ])
  end

  it "gives a show bigger than the budget a day of its own" do
    big = described_class.call([ [ adjustment("1990-12-02", -7.5, :lossless), 500 ] ],
                               start_date: Date.new(2026, 12, 1), daily_bytes: 100)
    expect(big.first.day).to eq(Date.new(2026, 12, 1))
  end

  it "promises the old URL through two days after the scheduled day" do
    expect(entries.first.old_url_works_through).to eq(Date.new(2026, 12, 3))
  end
end
