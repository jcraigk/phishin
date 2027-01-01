require "rails_helper"

RSpec.describe Admin::TitleKey do
  {
    "Dinner & A Movie" => "Dinner and a Movie",
    "What’s the Use" => "What's the Use?",
    "Simple>" => "Simple",
    " ac/dc  bag " => "AC/DC Bag"
  }.each do |written, title|
    it "treats #{written.inspect} as #{title.inspect}" do
      expect(described_class.call(written)).to eq(described_class.call(title))
    end
  end

  it "keeps different songs apart" do
    expect(described_class.call("Tweezer")).not_to eq(described_class.call("Tweezer Reprise"))
  end

  it "keeps accented letters" do
    expect(described_class.call("Olé")).to eq("olé")
  end
end
