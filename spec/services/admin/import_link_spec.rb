require "rails_helper"

RSpec.describe Admin::ImportLink do
  it "uses Google Drive for a Drive link" do
    expect(described_class.for("https://drive.google.com/drive/folders/abc")).to be_a(Admin::DriveFolder)
  end

  [ "https://archive.org/details/ph2026-12-30.ck61", "ph2026-12-30.ck61" ].each do |text|
    it "uses archive.org for #{text}" do
      item = described_class.for(text)
      expect(item).to be_a(Admin::ArchiveItem)
      expect(item.headline).to eq("ph2026-12-30.ck61")
      expect(item.source_url).to eq("https://archive.org/details/ph2026-12-30.ck61")
    end
  end
end
