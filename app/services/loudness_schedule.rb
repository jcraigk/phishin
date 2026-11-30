class LoudnessSchedule
  ZONE = "America/Los_Angeles"
  OLD_URL_DAYS = 2

  Entry = Data.define(:day, :adjustment, :bytes) do
    def old_url_works_through = day + OLD_URL_DAYS
  end

  def self.call(...) = new(...).call

  def self.today = Time.current.in_time_zone(ZONE).to_date

  def initialize(sized_adjustments, start_date:, daily_bytes:)
    @sized_adjustments = sized_adjustments
    @start_date = start_date
    @daily_bytes = daily_bytes
  end

  def call
    day = @start_date
    used = 0
    ordered.map do |adjustment, bytes|
      if used.positive? && used + bytes > @daily_bytes
        day += 1
        used = 0
      end
      used += bytes
      Entry.new(day:, adjustment:, bytes:)
    end
  end

  private

  def ordered
    @sized_adjustments.sort_by { |adjustment, _| [ phase(adjustment), adjustment.date ] }
  end

  def phase(adjustment)
    return 2 if adjustment.method == :limiter
    adjustment.gain_db.negative? ? 0 : 1
  end
end
