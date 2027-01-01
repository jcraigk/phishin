class Admin::LostJobsJob
  include Sidekiq::Job

  QUIET_FOR = 2.minutes
  MESSAGE = "Interrupted, probably by a deploy. Start it again.".freeze

  sidekiq_options retry: 0

  def perform
    lost = AdminJob.active.where(updated_at: ...QUIET_FOR.ago).to_a
    return if lost.empty?
    alive = alive_ids
    lost.each do |job|
      next if alive.include?(job.id)
      job.update!(status: job.cancel_requested_at ? "cancelled" : "failed", message: MESSAGE)
    end
  end

  private

  def alive_ids
    records = Sidekiq::WorkSet.new.map { |_process, _thread, work| work.job } +
              Sidekiq::Queue.all.flat_map(&:to_a) + Sidekiq::RetrySet.new.to_a
    records.select { it.klass.start_with?("Admin::") }.map { it.args[1] }
  end
end
