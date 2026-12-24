require "rails_helper"

RSpec.describe ShowDateParser do
  {
    "1997-11-22" => "1997-11-22",
    "12/31/99" => "1999-12-31",
    "Nov 22, 1997" => "1997-11-22",
    "22 November 1997" => "1997-11-22",
    "Halloween 1995" => "1995-10-31",
    "halloween '95" => "1995-10-31",
    "NYE 99" => "1999-12-31",
    "New Year's Eve 2013" => "2013-12-31",
    "Halloween 21" => "2021-10-31"
  }.each do |term, date|
    it "reads #{term} as #{date}" do
      expect(described_class.call(term)).to eq(Date.parse(date))
    end
  end

  [ "1997", "Fall 1997", "May", "November 1997", "tweezer", "1997-02-31", "", nil ].each do |term|
    it "does not read #{term.inspect} as a date" do
      expect(described_class.call(term)).to be_nil
    end
  end
end
