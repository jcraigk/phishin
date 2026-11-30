class LoudnessGain
  class Error < StandardError; end

  METHODS = %i[lossless limiter].freeze
  LIMIT_DBTP = -1.5
  OVERSAMPLE = 4
  DURATION_TOLERANCE_S = 0.1

  def self.call(...) = new(...).call

  def initialize(source:, destination:, gain_db:, method:)
    @source = source.to_s
    @destination = destination.to_s
    @gain_db = gain_db
    @method = method.to_sym
    raise Error, "Unknown method #{method}" unless METHODS.include?(@method)
  end

  def call
    @method == :lossless ? apply_lossless : apply_limiter
    verify_duration
    @destination
  end

  private

  def apply_lossless
    steps = (@gain_db / LoudnessReport::GAIN_STEP_DB).round
    unless (steps * LoudnessReport::GAIN_STEP_DB - @gain_db).abs < 0.01
      raise Error, "Lossless gain must be a multiple of #{LoudnessReport::GAIN_STEP_DB} dB, got #{@gain_db}"
    end
    FileUtils.cp(@source, @destination)
    run("mp3gain", "-q", "-c", "-s", "s", "-g", steps.to_s, @destination)
  end

  def apply_limiter
    rate = sample_rate
    limit = (10**(LIMIT_DBTP / 20.0)).round(4)
    chain = "aresample=#{rate * OVERSAMPLE},volume=#{@gain_db}dB," \
            "alimiter=limit=#{limit}:attack=5:release=100:level=disabled,aresample=#{rate}"
    run("ffmpeg", "-y", "-v", "error", "-i", @source, "-map", "0:a", "-af", chain,
        "-c:a", "libmp3lame", "-q:a", "0", @destination)
  end

  def sample_rate
    out = run("ffprobe", "-v", "error", "-select_streams", "a:0", "-show_entries", "stream=sample_rate",
              "-of", "csv=p=0", @source)
    out.to_i.nonzero? or raise Error, "No sample rate for #{@source}"
  end

  def duration(path)
    run("ffprobe", "-v", "error", "-show_entries", "format=duration", "-of", "csv=p=0", path).to_f
  end

  def verify_duration
    before = duration(@source)
    after = duration(@destination)
    return if (before - after).abs <= DURATION_TOLERANCE_S
    raise Error, "Duration changed from #{before}s to #{after}s for #{@source}"
  end

  def run(*command)
    out, err, status = Open3.capture3(*command)
    raise Error, "#{command.first} failed for #{@source}: #{err.lines.last(3).join.strip}" unless status.success?
    out
  end
end
