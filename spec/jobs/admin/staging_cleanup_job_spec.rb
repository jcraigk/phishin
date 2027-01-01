require "rails_helper"

RSpec.describe Admin::StagingCleanupJob do
  let(:staging) { create(:show, date: "2024-07-19") }
  let(:committed) { create(:show, date: "2024-07-20") }

  let(:root) { Pathname(Dir.mktmpdir) }

  before do
    stub_const("Admin::StagingDir::ROOT", root)
    create(:staged_source, show: staging)
    [ staging, committed ].each { Admin::StagingDir.new(it).reset! }
    FileUtils.mkdir_p(Admin::StagingDir::ROOT.join("1999-12-31"))
  end

  after { FileUtils.rm_rf(root) }

  it "removes directories whose show has no staged sources, and unknown dates" do
    described_class.new.perform
    expect(Dir.exist?(Admin::StagingDir.new(staging).root)).to be(true)
    expect(Dir.exist?(Admin::StagingDir.new(committed).root)).to be(false)
    expect(Dir.exist?(Admin::StagingDir::ROOT.join("1999-12-31"))).to be(false)
  end
end
