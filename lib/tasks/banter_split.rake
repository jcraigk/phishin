require "shellwords"

module BanterSplit
  SCAN_SCRIPT = "scripts/audio_banter_split_analysis.py".freeze
  SCAN_ROOT = "data/banter_split".freeze

  def self.run(args, log_path: nil)
    unless system("which uv > /dev/null 2>&1")
      abort "uv not found. Install it first: https://docs.astral.sh/uv/"
    end

    cmd = [ "uv", "run", SCAN_SCRIPT, *args ]
    cmd.concat(Shellwords.split(ENV.fetch("EXTRA", "")))

    shell = Shellwords.join(cmd)
    shell = "set -o pipefail; #{shell} 2>&1 | tee -a #{Shellwords.escape(log_path)}" if log_path

    puts "Running: #{shell}"
    ok = system("bash", "-c", shell)
    puts ok ? "Done." : "FAILED (see output above)"
    ok
  end

  def self.scan(selector, log_path: nil)
    run([ *selector, "--out-dir", SCAN_ROOT ], log_path:)
  end
end

namespace :banter_split do
  desc "Scan one show's breaks between tracks (rake banter_split:show[1997-11-22])"
  task :show, [ :date ] do |_t, args|
    abort "Usage: rake banter_split:show[YYYY-MM-DD]" unless args[:date]
    exit 1 unless BanterSplit.scan([ "--show", args[:date] ])
  end

  desc "Scan one year of shows, resuming where it stopped (rake banter_split:year[1997])"
  task :year, [ :year ] do |_t, args|
    abort "Usage: rake banter_split:year[YYYY]" unless args[:year]
    FileUtils.mkdir_p(BanterSplit::SCAN_ROOT)
    log = "#{BanterSplit::SCAN_ROOT}/#{args[:year]}.log"
    exit 1 unless BanterSplit.scan([ "--year", args[:year] ], log_path: log)
  end

  desc "Scan a range of years (rake banter_split:all or banter_split:all[1983,1999])"
  task :all, [ :start_year, :end_year ] do |_t, args|
    first = (args[:start_year] || 1983).to_i
    last = (args[:end_year] || Date.today.year).to_i
    FileUtils.mkdir_p(BanterSplit::SCAN_ROOT)
    failed = (first..last).reject do |year|
      BanterSplit.scan([ "--year", year.to_s ], log_path: "#{BanterSplit::SCAN_ROOT}/#{year}.log")
    end
    abort "Failed years: #{failed.join(', ')}" if failed.any?
  end

  desc "Build summary.json and report.html from every year's report.json"
  task :report do
    exit 1 unless BanterSplit.run([ "--report", BanterSplit::SCAN_ROOT ])
    puts "Report: #{BanterSplit::SCAN_ROOT}/report.html"
  end
end
