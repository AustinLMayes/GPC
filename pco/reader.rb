require "json"
require "optparse"
require_relative "pco"

options = { type: "Sunday AM Service", plan: "next", json: false }
OptionParser.new do |opts|
    opts.banner = "Usage: ruby pco/reader.rb [--type NAME] [--plan ID|next] [--json]"
    opts.on("--type NAME") { |v| options[:type] = v }
    opts.on("--plan ID") { |v| options[:plan] = v }
    opts.on("--json") { options[:json] = true }
end.parse!

out = $stdout
$stdout = $stderr

def clock(seconds)
    sign = seconds < 0 ? "-" : ""
    "#{sign}#{seconds.abs / 60}:#{format("%02d", seconds.abs % 60)}"
end

def song_line(item)
    key = item[:key_name].to_s.empty? ? "no key set" : "key #{item[:key_name]}"
    arrangement = item[:arrangement_name] || "no arrangement"
    line = "#{item[:title]} (#{arrangement}, #{key})"
    return line if item[:arrangement_keys].empty?
    "#{line} [arrangement keys: #{item[:arrangement_keys].join(", ")}]"
end

type_id = PCO.find_service_type_by_name(options[:type])["id"]
plan_id = options[:plan]
if plan_id == "next"
    plan = PCO.get_plan(type_id).first
    error "No upcoming #{options[:type]} plan" if plan.nil?
    plan_id = plan["id"]
end

sheet = { service_type: options[:type] }.merge(PCO.plan_run_sheet(type_id, plan_id))

if options[:json]
    out.puts JSON.pretty_generate(sheet)
    exit
end

out.puts "#{sheet[:service_type]} - #{sheet[:dates]} (plan #{sheet[:id]})"
sheet[:items].each do |item|
    if item[:item_type] == "header"
        out.puts "", item[:title]
        next
    end
    title = item[:item_type] == "song" ? song_line(item) : item[:title]
    out.puts "  #{clock(item[:start_offset]).rjust(6)}  #{clock(item[:length]).rjust(5)}  #{title}"
    item[:description].to_s.each_line { |line| out.puts "                  #{line.rstrip}" }
    item[:notes].each { |note| out.puts "                  #{note[:category]}: #{note[:content]}" }
end
