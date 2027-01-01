module Admin::TitleKey
  def self.call(title)
    title.to_s.downcase.gsub("&", " and ").gsub(/[^\p{L}\p{N}]/, "")
  end
end
