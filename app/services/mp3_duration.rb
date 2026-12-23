class Mp3Duration
  class Error < StandardError; end

  HEADER_TOLERANCE_S = 1.0

  def self.call(...) = new(...).call

  def initialize(path)
    @path = path.to_s
  end

  def call
    header_s, counted_s = probe
    (header_s - counted_s).abs <= HEADER_TOLERANCE_S ? header_s : counted_s
  end

  private

  def probe
    out, err, status = Open3.capture3(
      "ffprobe", "-v", "error", "-select_streams", "a:0", "-count_packets",
      "-show_entries", "stream=nb_read_packets,sample_rate:format=duration", "-of", "json", @path
    )
    raise Error, "ffprobe failed for #{@path}: #{err}" unless status.success?
    data = JSON.parse(out)
    stream = data.fetch("streams").first or raise Error, "No audio stream in #{@path}"
    rate = stream["sample_rate"].to_i
    raise Error, "No sample rate for #{@path}" if rate.zero?
    [ data.dig("format", "duration").to_f, stream["nb_read_packets"].to_i * samples_per_frame(rate) / rate.to_f ]
  end

  def samples_per_frame(rate)
    rate >= 32_000 ? 1152 : 576
  end
end
