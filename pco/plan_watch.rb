require "fileutils"
require "json"
require "open3"
require "optparse"
require "time"
require_relative "pco"
require_relative "plan_diff"

class PlanWatch
    DAYS = 10
    MORNING = 7
    NIGHT = 22
    SECTIONS = %i[items times people].freeze
    SONGS_FRESH = 12 * 3600
    HEADLINE = 3
    LONGEST_CARD = 40

    def self.announced(file, now)
        return {} unless File.exist?(file)

        fresh = now - File.mtime(file) < SONGS_FRESH
        JSON.parse(File.read(file)).filter_map { |plan_id, songs| [plan_id, songs || :waiting] if songs || fresh }.to_h
    end

    attr_reader :failed

    def initialize(state, announced, board, now: Time.now, dry_run: false)
        @state, @announced, @board, @now, @dry_run = state, announced, board, now, dry_run
        @entries = File.exist?(state) ? JSON.parse(File.read(state), symbolize_names: true) : []
        @failed = false
    end

    def run
        return puts("Nothing goes out before #{MORNING}:00, so the next look is then") if night? && !@dry_run

        plans = PCO.upcoming(@now, @now + DAYS * 86_400)
        @entries.select! { |entry| Time.parse(entry[:copy][:service_at]) > @now }
        plans += @entries.map { |entry| entry[:copy] }.reject { |copy| plans.any? { |plan| plan[:plan_id] == copy[:plan_id] } }
        plans.each { |plan| look(plan, plans) }
        save
    end

    private

    def night? = @now.hour >= NIGHT || @now.hour < MORNING

    def look(plan, plans)
        entry = @entries.find { |e| e[:copy][:plan_id] == plan[:plan_id] }
        return deleted(entry, plans) if entry && plan.equal?(entry[:copy]) && !PCO.plan?(plan[:service_type_id], plan[:plan_id])

        copy = read(plan, entry && entry[:copy])
        day = day(copy, plans)
        unknown = PlanDiff.unknown_teams(copy[:people])
        puts "#{day}: unknown team #{unknown.join(", ")}, so its people are left out" if unknown.any?
        songs = @announced.fetch(plan[:plan_id], {})
        if entry.nil?
            @entries << { copy: copy, said: [], songs_heard: songs.is_a?(Hash) && songs.any? }
            return puts "#{day}: first look, #{copy[:items].size} items and #{copy[:people].size} people"
        end

        lines = PlanDiff.lines(entry[:copy], copy, announced: entry[:songs_heard] ? {} : songs)
        lines.empty? ? puts("#{day}: no change") : tell(entry, day, lines)
        entry[:songs_heard] ||= songs.is_a?(Hash) && songs.any? && !copy[:items].equal?(entry[:copy][:items])
        entry[:copy] = copy
        save
    rescue StandardError => e
        puts "Plan #{plan[:plan_id]} couldn't be checked: #{e.class} #{e.message}"
        @failed = true
    end

    def deleted(entry, plans)
        tell(entry, day(entry[:copy], plans), [PlanDiff::Line.new("the whole plan was deleted", true)])
        @entries.delete(entry)
        save
    end

    def read(plan, good)
        copy = PCO.plan_copy(plan[:service_type_id], plan[:plan_id]).merge(service_type: plan[:service_type])
        copy[:service_at] ||= plan[:service_at]
        empty = SECTIONS.select { |section| copy[section].empty? && good && good[section].any? }
        return copy if empty.empty?

        puts "Plan #{plan[:plan_id]} came back with no #{empty.join(" or ")}, so the last good copy stays"
        copy.merge(good.slice(*empty))
    end

    def tell(entry, day, lines)
        pushed, quiet = lines.partition(&:push).map { |some| some.map { |line| line.text.delete("<>") } }
        texts = pushed + quiet
        thread = "plan/#{entry[:copy][:plan_id]}"
        earlier = @board.up?(thread) ? entry[:said] : []
        first = (pushed.any? ? pushed : quiet).first(HEADLINE)
        more = texts.size - first.size
        headline = [*first, *("#{more} more change#{"s" if more > 1}" if more > 0)].join("; ")
        body = [bullets(texts), *(["Before that:", bullets(earlier)] if earlier.any?)].join("\n\n")
        @board.tell(thread, "#{day}: #{headline}", body, pushed.any?)
        entry[:said] = (texts + earlier).first(LONGEST_CARD)
    end

    def bullets(texts) = texts.map { |text| "- #{text}" }.join("\n")

    def day(plan, plans)
        name = day_name(plan)
        same = plans.any? { |other| other[:plan_id] != plan[:plan_id] && day_name(other) == name }
        same ? "#{name}, #{plan[:title] || plan[:service_type]}" : name
    end

    def day_name(plan)
        at = Time.parse(plan[:service_at]).getlocal
        name = at.strftime(at.to_date - @now.to_date < 7 ? "%A" : "%A, %B %-d")
        at.sunday? && at.hour >= 12 ? "#{name} night" : name
    end

    def save
        return if @dry_run

        FileUtils.mkdir_p(File.dirname(@state))
        File.write("#{@state}.new", JSON.generate(@entries), perm: 0o600)
        File.rename("#{@state}.new", @state)
    end
end

class PlanBoard
    def up?(thread)
        out, status = Open3.capture2e("ax", "queue", "has", "--thread", thread)
        raise "ax queue has failed: #{out.strip}" unless status.success? || out.match?(/^not queued/)

        out.match?(/^queued:/)
    end

    def tell(thread, what, body, push)
        out, status = Open3.capture2e("ax", "tell", "--kind", "notify", "--board", "--thread", thread, "--replace",
            *("--quiet" unless push), "--what", what, "--body-file", "-", stdin_data: body)
        raise "ax tell failed: #{out.strip}" unless status.success? && out.match?(/^notify: on the Now board/)

        puts "#{push ? "Pushed" : "Card only"}: #{what}"
    end
end

class DryBoard
    def up?(_thread) = false

    def tell(_thread, what, body, push)
        puts "Would #{push ? "push" : "put on the card only"}: #{what}", body
    end
end

if $PROGRAM_NAME == __FILE__
    folder = File.expand_path("~/.local/state/gpc")
    options = { state: "#{folder}/plan-watch.json", songs: "#{folder}/song-watch.json", dry_run: false }
    OptionParser.new do |opts|
        opts.banner = "Usage: ruby pco/plan_watch.rb [--state FILE] [--songs FILE] [--dry-run]"
        opts.on("--state FILE", "The last good copy of each plan") { |v| options[:state] = v }
        opts.on("--songs FILE", "What song_watch.rb has announced, so it isn't pushed twice") { |v| options[:songs] = v }
        opts.on("--dry-run", "Print what would be sent and save nothing") { options[:dry_run] = true }
    end.parse!

    now = Time.now
    board = options[:dry_run] ? DryBoard.new : PlanBoard.new
    watch = PlanWatch.new(options[:state], PlanWatch.announced(options[:songs], now), board, now: now, dry_run: options[:dry_run])
    watch.run
    exit 1 if watch.failed
end
