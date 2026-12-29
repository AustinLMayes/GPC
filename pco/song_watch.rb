require "fileutils"
require "json"
require "open3"
require "optparse"
require "time"
require_relative "pco"

module SongWatch
    extend self

    PLACEHOLDER = /\Asong(\s+(\d+|reprise))?\z/i
    SONGS = 3

    def songs(items)
        worship = false
        items.filter_map do |item|
            worship = item[:title].match?(/worship/i) if item[:item_type] == "header"
            next if item[:item_type] == "header" || item[:title].match?(PLACEHOLDER)
            next unless item[:item_type] == "song" || worship
            [item[:title], item[:key_name]].compact.join(", ")
        end.uniq
    end

    def ready?(items)
        found = songs(items)
        found.size >= SONGS || (found.any? && items.none? { |item| item[:title].match?(PLACEHOLDER) })
    end
end

if $PROGRAM_NAME == __FILE__
    options = { state: File.expand_path("~/.local/state/gpc/song-watch.json"), dry_run: false }
    OptionParser.new do |opts|
        opts.banner = "Usage: ruby pco/song_watch.rb --title TEXT --from DATE --until DATE [--job SLUG] [--dry-run]"
        opts.on("--title TEXT") { |v| options[:title] = v }
        opts.on("--from DATE") { |v| options[:from] = Time.parse(v) }
        opts.on("--until DATE") { |v| options[:until] = Time.parse(v) + 86_399 }
        opts.on("--job SLUG", "Remove this ax job once every plan has its songs or has passed") { |v| options[:job] = v }
        opts.on("--state FILE") { |v| options[:state] = v }
        opts.on("--dry-run") { options[:dry_run] = true }
    end.parse!
    missing = %i[title from until].reject { |name| options[name] }
    abort "Missing #{missing.map { |name| "--#{name}" }.join(", ")}" if missing.any?

    told = File.exist?(options[:state]) ? JSON.parse(File.read(options[:state])) : []
    plans = PCO.upcoming(options[:from], options[:until]).select { |plan| plan[:title].to_s.include?(options[:title]) }
    abort "No #{options[:title]} plans found" if plans.empty?

    waiting = plans.reject { |plan| told.include?(plan[:plan_id]) || Time.parse(plan[:service_at]) < Time.now }
    waiting.each do |plan|
        items = PCO.plan_run_sheet(plan[:service_type_id], plan[:plan_id])[:items]
        songs = SongWatch.songs(items)
        day = Time.parse(plan[:service_at]).getlocal.strftime("%A")
        puts "#{day}: #{SongWatch.ready?(items) ? "ready" : "waiting"} (#{songs.join("; ")})"
        next if options[:dry_run] || !SongWatch.ready?(items)

        left = waiting.count { |other| !told.include?(other[:plan_id]) } - 1
        body = "#{songs.map { |song| "- #{song}" }.join("\n")}\n\n#{left.zero? ? "That's every night." : "#{left} still to come."}"
        out, status = Open3.capture2e("ax", "tell", "--kind", "notify", "--board", "--thread", "songs/#{plan[:plan_id]}",
            "--what", "The songs are in for #{day}", "--body-file", "-", stdin_data: body)
        abort "ax tell failed: #{out.strip}" unless status.success?

        told << plan[:plan_id]
        FileUtils.mkdir_p(File.dirname(options[:state]))
        File.write(options[:state], JSON.generate(told))
    end

    finished = plans.all? { |plan| told.include?(plan[:plan_id]) || Time.parse(plan[:service_at]) < Time.now }
    system("ax", "job", "remove", options[:job]) if finished && options[:job] && !options[:dry_run]
end
