class LoudnessMeter
  class Error < StandardError; end

  Result = Data.define(:integrated_lufs, :range_lu, :true_peak_db, :max_short_term_lufs)

  SILENCE_FLOOR = -70.0
  NUMBER = /(-?(?:\d+(?:\.\d+)?|inf))/

  def self.call(path) = new(path).call

  def initialize(path)
    @path = path.to_s
  end

  def call
    log = run_ffmpeg
    summary = log.split("Summary:", 2).last
    raise Error, "No ebur128 summary for #{@path}" if summary.nil? || summary == log

    Result.new(
      integrated_lufs: audible(summary[/I:\s+#{NUMBER}\s+LUFS/, 1]),
      range_lu: summary[/LRA:\s+#{NUMBER}\s+LU/, 1]&.to_f,
      true_peak_db: audible(summary[/Peak:\s+#{NUMBER}\s+dBFS/, 1]),
      max_short_term_lufs: max_short_term(log)
    )
  end

  private

  def run_ffmpeg
    _out, err, status = Open3.capture3(
      "ffmpeg", "-nostats", "-hide_banner", "-i", @path,
      "-af", "ebur128=peak=true:framelog=info", "-f", "null", "-"
    )
    raise Error, "ffmpeg failed for #{@path}: #{err.lines.last(3).join.strip}" unless status.success?
    err
  end

  def audible(value)
    return nil if value.nil? || value.include?("inf")
    number = value.to_f
    number > SILENCE_FLOOR ? number : nil
  end

  def max_short_term(log)
    log.scan(/ S:\s*#{NUMBER}/).flatten.filter_map { audible(it) }.max
  end
end
