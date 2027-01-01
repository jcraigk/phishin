require "rails_helper"

RSpec.describe Admin::LostJobsJob do
  let(:show) { create(:show, date: "2026-12-30") }
  let!(:job) { create(:admin_job, kind: "ingest", show:, status: "running", message: "Downloading 1 of 19", updated_at: 10.minutes.ago) }

  def record(id) = instance_double(Sidekiq::JobRecord, klass: "Admin::IngestStagingJob", args: [ show.id, id, [], "x" ])

  def sidekiq(working: [], queued: [], retrying: [])
    allow(Sidekiq::WorkSet).to receive(:new).and_return(working.map { [ "pid", "tid", instance_double(Sidekiq::Work, job: record(it)) ] })
    allow(Sidekiq::Queue).to receive(:all).and_return([ queued.map { record(it) } ])
    allow(Sidekiq::RetrySet).to receive(:new).and_return(retrying.map { record(it) })
  end

  it "fails a running job that no worker has" do
    sidekiq
    described_class.new.perform
    expect(job.reload).to have_attributes(status: "failed", message: "Interrupted, probably by a deploy. Start it again.")
  end

  it "marks it cancelled when a cancel was already asked for" do
    sidekiq
    job.update_columns(cancel_requested_at: 9.minutes.ago)
    described_class.new.perform
    expect(job.reload.status).to eq("cancelled")
  end

  %i[working queued retrying].each do |place|
    it "leaves a #{place} job alone however long it has been quiet" do
      sidekiq(place => [ job.id ])
      described_class.new.perform
      expect(job.reload.status).to eq("running")
    end
  end

  it "leaves a job alone that was just enqueued or just reported progress" do
    sidekiq
    job.update_columns(updated_at: 30.seconds.ago)
    described_class.new.perform
    expect(job.reload.status).to eq("running")
  end

  it "leaves finished jobs alone" do
    sidekiq
    job.update_columns(status: "done")
    described_class.new.perform
    expect(job.reload.status).to eq("done")
  end
end
