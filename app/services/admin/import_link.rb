module Admin::ImportLink
  def self.for(text)
    Admin::DriveFolder.link?(text) ? Admin::DriveFolder.new(text) : Admin::ArchiveItem.new(text)
  end
end
