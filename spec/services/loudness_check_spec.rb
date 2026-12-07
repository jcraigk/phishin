require "rails_helper"

RSpec.describe LoudnessCheck do
  subject(:check) { described_class.call(show) }

  let(:show) { create(:show, date: "1995-10-05") }

  def track(position, lufs:, peak: -0.5)
    create(:track, show:, position:, duration: 300_000, loudness_lufs: lufs, true_peak_db: peak)
  end

  before { allow(described_class).to receive(:reference_lufs).and_return(-16.7) }

  context "with a loud show" do
    before { [ 1, 2 ].each { track(it, lufs: -12.0) } }

    it "flags it and offers a lossless cut" do
      expect([ check.flagged?, check.fix ]).to eq([ true, LoudnessCheck::Fix.new(gain_db: -4.5, method: :lossless) ])
    end

    it "serializes the check for the admin API" do
      expect(check.as_json).to include(
        "lufs" => -12.0, "reference_lufs" => -16.7, "deviation_lu" => 4.7, "flagged" => true,
        "tracks_measured" => 2, "tracks_total" => 2, "fix" => { "gain_db" => -4.5, "method" => "lossless" }
      )
    end
  end

  context "with a quiet, peak-bound show 4+ LU down" do
    before { [ 1, 2 ].each { track(it, lufs: -22.0, peak: -0.2) } }

    it "offers a limiter boost to the reference" do
      expect(check.fix).to eq(LoudnessCheck::Fix.new(gain_db: 5.3, method: :limiter))
    end
  end

  context "with a show in range" do
    before { [ 1, 2 ].each { track(it, lufs: -17.0) } }

    it "neither flags it nor offers a fix" do
      expect([ check.flagged?, check.fix ]).to eq([ false, nil ])
    end
  end

  context "with a partly measured show" do
    before do
      track(1, lufs: -12.0)
      create(:track, show:, position: 2, duration: 300_000)
    end

    it "reports the unmeasured track and offers no fix" do
      expect([ check.fully_measured?, check.tracks_measured, check.tracks_total, check.fix ]).to eq([ false, 1, 2, nil ])
    end
  end

  context "with no measured tracks" do
    before { create(:track, show:, position: 1, duration: 300_000) }

    it "has no loudness, no flag and no fix" do
      expect([ check.lufs, check.flagged?, check.fix, check.tracks_total ]).to eq([ nil, false, nil, 1 ])
    end
  end

  describe ".reference_lufs" do
    before { allow(described_class).to receive(:reference_lufs).and_call_original }

    it "uses the library median" do
      [ 1, 2 ].each { track(it, lufs: -18.0) }
      expect(described_class.reference_lufs).to eq(-18.0)
    end
  end
end
