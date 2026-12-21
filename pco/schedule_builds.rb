require "json"
require "open3"
require "optparse"
require "time"
require_relative "pco"
require_relative "build_schedule"

options = { days: 14, from: Time.now, dry_run: false }
OptionParser.new do |opts|
    opts.banner = "Usage: ruby pco/schedule_builds.rb [--days N] [--from TIME] [--dry-run]"
    opts.on("--days N", Integer) { |v| options[:days] = v }
    opts.on("--from TIME") { |v| options[:from] = Time.parse(v) }
    opts.on("--dry-run") { options[:dry_run] = true }
end.parse!

out = $stdout
$stdout = $stderr

tasks, status = Open3.capture2("ax", "job", "tasks", "--json")
abort "ax job tasks failed" unless status.success?

from = options[:from]
builds = BuildSchedule.missing(PCO.upcoming(from, from + options[:days] * 86_400), JSON.parse(tasks))
builds = BuildSchedule.add(builds) unless options[:dry_run]
out.puts JSON.pretty_generate(builds)
