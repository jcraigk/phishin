class Admin::LoudnessFixJob
  include Sidekiq::Job

  sidekiq_options retry: 0

  NOTHING_TO_FIX = "Nothing to fix: loudness is within range".freeze
  ALREADY_RUNNING = "A loudness fix is already running for this show".freeze

  class Error < StandardError; end

  def self.backup_dir
    dir = ENV.fetch("LOUDNESS_BACKUP_DIR", nil)
    return dir if dir.present?
    raise Error, "LOUDNESS_BACKUP_DIR must be set to keep limiter originals" if Rails.env.production?
    Rails.root.join("tmp/loudness_backups").to_s
  end

  def perform(show_id, admin_job_id)
    show = Show.find(show_id)
    admin_job = AdminJob.find(admin_job_id)

    admin_job.run! do
      fix = LoudnessCheck.call(show).fix or raise Error, NOTHING_TO_FIX
      backup_dir = (self.class.backup_dir if fix.method == :limiter)
      tracks = show.tracks.with_audio.order(:position).to_a
      apply(admin_job, tracks, fix, backup_dir)
      admin_job.update!(message: "Applied #{format('%+.1f', fix.gain_db)} dB (#{fix.method}) to #{tracks.size} tracks")
    end
  end

  private

  def apply(admin_job, tracks, fix, backup_dir)
    tracks.each_with_index do |track, index|
      admin_job.progress!((index * 100.0 / tracks.size).round, "Adjusting #{index + 1} of #{tracks.size} · #{track.title}")
      begin
        track.apply_loudness_gain!(gain_db: fix.gain_db, method: fix.method, backup_dir:)
      rescue StandardError => e
        raise e.class, "Track #{track.position} (#{track.title}): #{e.message}"
      end
    end
  ensure
    Rails.cache.clear
  end
end
