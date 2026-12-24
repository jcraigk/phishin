require "rails_helper"

RSpec.describe Admin::PhishnetEnrichment do
  let(:date) { "1995-10-31" }
  let(:show) { create(:show, date:) }
  let(:notes_service) { instance_double(TeaseSyncService, call: nil) }
  let(:chart_service) { instance_double(TeaseChartSyncService, call: nil) }

  before do
    allow(DebutTagService).to receive(:call)
    allow(LoreSyncService).to receive(:call)
    allow(TeaseSyncService).to receive(:new).and_return(notes_service)
    allow(TeaseChartSyncService).to receive(:new).and_return(chart_service)
  end

  it "runs every Phish.net enrichment step for the show" do
    described_class.call(show)

    expect(DebutTagService).to have_received(:call).with(show)
    expect(LoreSyncService).to have_received(:call).with(date:)
    expect(TeaseSyncService).to have_received(:new).with(date:, apply: true)
    expect(TeaseChartSyncService).to have_received(:new).with(start_date: date, end_date: date, apply: true)
  end

  it "reports progress for each step" do
    messages = []
    described_class.call(show) { |message| messages << message }
    expect(messages.size).to eq(described_class::STEPS.size)
  end

  context "when a step raises" do
    before { allow(notes_service).to receive(:call).and_raise(StandardError, "pnet down") }

    it "returns a warning" do
      expect(described_class.call(show)).to contain_exactly(a_string_including("pnet down"))
    end

    it "still runs the remaining steps" do
      described_class.call(show)
      expect(chart_service).to have_received(:call)
    end
  end
end
