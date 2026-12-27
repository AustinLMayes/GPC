require "json"
require "open3"
require "optparse"
require "time"
require_relative "pco"
require_relative "build_schedule"
require_relative "watch_schedule"

options = { days: 14, from: Time.now, dry_run: false, only: "all" }
OptionParser.new do |opts|
    opts.banner = "Usage: ruby pco/schedule_builds.rb [--days N] [--from TIME] [--only builds|watches] [--dry-run]"
    opts.on("--days N", Integer) { |v| options[:days] = v }
    opts.on("--from TIME") { |v| options[:from] = Time.parse(v) }
    opts.on("--only KIND", %w[builds watches]) { |v| options[:only] = v }
    opts.on("--dry-run") { options[:dry_run] = true }
end.parse!

out = $stdout
$stdout = $stderr

tasks, status = Open3.capture2("ax", "job", "tasks", "--json")
abort "ax job tasks failed" unless status.success?

from = options[:from]
to = from + options[:days] * 86_400
tasks = JSON.parse(tasks)
plans = PCO.upcoming(from, to)
jobs = []
jobs += BuildSchedule.missing(plans, tasks) unless options[:only] == "watches"
jobs += WatchSchedule.changes(plans, tasks, from, to) unless options[:only] == "builds"
jobs = BuildSchedule.apply(jobs) unless options[:dry_run]
out.puts JSON.pretty_generate(jobs)
exit 1 if jobs.any? { |job| job[:ok] == false }
