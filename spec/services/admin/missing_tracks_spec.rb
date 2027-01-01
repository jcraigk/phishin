require "rails_helper"

RSpec.describe Admin::MissingTracks do
  let(:listed) { (1..22).map { format("show.t%02d.flac", it) } }
  let(:arrived) { listed - [ "show.t15.flac" ] }

  def tags(numbers, total)
    numbers.map { { "track" => it.to_s, "tracktotal" => total.to_s } }
  end

  def missing(filenames: arrived, lists: [], tags: [])
    described_class.call(filenames:, lists:, tags:)
  end

  it "names the file a fingerprint list has and the import lacks" do
    expect(missing(lists: [ listed ])).to eq([ "show.t15.flac" ])
  end

  it "ignores case, folders and non-audio entries in the list" do
    expect(missing(lists: [ [ "Disc 1/SHOW.T01.FLAC", "cover.jpg" ] ])).to eq([])
  end

  it "says nothing when the list matches none of the files" do
    expect(missing(lists: [ [ "original01.flac", "original02.flac" ] ])).to eq([])
  end

  it "ignores a list of the raw masters beside a list that matches" do
    expect(missing(filenames: listed, lists: [ listed, [ "raw01.flac", "raw02.flac" ] ])).to eq([])
  end

  it "uses the tagged track total when there is no list" do
    expect(missing(tags: tags([ *1..14, *16..22 ], 22))).to eq([ "Track 15" ])
  end

  it "reads a total written as 1/3" do
    expect(missing(filenames: %w[a b], tags: [ { "track" => "1/3" }, { "track" => "3/3" } ])).to eq([ "Track 2" ])
  end

  it "says nothing when tracks are numbered per disc" do
    expect(missing(tags: tags([ 1, 2, 1, 2 ], 3))).to eq([])
  end

  it "says nothing when the totals disagree or some are absent" do
    expect(missing(tags: tags([ 1 ], 2) + tags([ 3 ], 4))).to eq([])
    expect(missing(tags: tags([ 1 ], 3) + [ {} ])).to eq([])
  end

  it "says nothing when everything arrived" do
    expect(missing(filenames: listed, lists: [ listed ], tags: tags(1..22, 22))).to eq([])
  end
end
