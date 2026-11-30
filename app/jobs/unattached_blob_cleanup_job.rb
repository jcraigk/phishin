class UnattachedBlobCleanupJob
  include Sidekiq::Job

  RETENTION = 1.day
  SUPERSEDED_RETENTION = 48.hours

  def perform
    ActiveStorage::Blob.unattached
                       .where(created_at: ..RETENTION.ago)
                       .where.not(id: recently_superseded)
                       .find_each(&:purge_later)
  end

  private

  def recently_superseded
    ActiveStorage::Blob.where(
      "(active_storage_blobs.metadata::jsonb ->> 'superseded_at')::timestamptz > ?", SUPERSEDED_RETENTION.ago
    ).select(:id)
  end
end
