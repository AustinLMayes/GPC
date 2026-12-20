require "json"
require "optparse"
require "time"
require_relative "pco"

options = { days: 14, from: Time.now }
OptionParser.new do |opts|
    opts.banner = "Usage: ruby pco/upcoming.rb [--days N] [--from TIME]"
    opts.on("--days N", Integer) { |v| options[:days] = v }
    opts.on("--from TIME") { |v| options[:from] = Time.parse(v) }
end.parse!

out = $stdout
$stdout = $stderr

from = options[:from]
out.puts JSON.pretty_generate(PCO.upcoming(from, from + options[:days] * 86_400))
