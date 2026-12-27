require_relative "show"
require_relative "../macros"

class Flow
    SEGMENTS = {
        prex: ["COLOR - PreX Brand", "SEG - PreX"],
        one_min: ["COLOR - 1 MIN Brand", "SEG - Countdown"],
        prelim: ["COLOR - Prelim Brand", "SEG - Prelim"],
        video: ["COLOR - Video Brand", "SEG - Video"],
        sermon: ["COLOR - Sermon Series", "SEG - Sermon"],
        prayer: ["COLOR - Prayer Blue", "SEG - Prayer"],
        postx: ["COLOR - PostX Brand", "SEG - PostX"]
    }
    SPEEDS = { "fast" => "SEG - Fast Song", "med" => "SEG - Med Song", "slow" => "SEG - Slow Song" }

    Slot = Struct.new(:kind, :title, :id, :seg, :speed) do
        def song?
            kind == :song
        end
    end

    attr_reader :slots

    def self.plain(title)
        title.downcase.gsub(/[^a-z0-9]/, "")
    end

    def initialize(show, items, songs: {}, after: {})
        @show = show
        @slots = [segment(:prex), segment(:one_min)] + service_slots(items, after) + %i[sermon prayer postx].map { |kind| segment(kind) }
        raise "#{@slots.size} slots don't fit before POWER DOWN at x#{Show::LAST_X}" if @slots.size >= Show::LAST_X
        songs.each { |name, look| fill(name, look) }
        check
    end

    def rows
        slots.each.with_index(1).reject { |slot, _| slot.id.nil? }.to_h { |slot, x| [x, slot.id] }.merge(Show::LAST_X => @show.find("POWER DOWN"))
    end

    def macros
        before = Show.releases(built.map(&:id))
        built.to_h do |slot|
            lines = [Macros.trigger(slot.seg, cue: nil)]
            lines << Macros.trigger(@show.find("REL UTILITY"), cue: nil) if slot.id == built.first.id
            [slot.id, lines + before.fetch(slot.id, []).map { |id| Macros.release(id) }]
        end
    end

    def warnings
        sets = slots.chunk_while { |a, b| a.song? && b.song? }.select { |set| set.first.song? }
        sets.flat_map do |first, *rest|
            res = rest.select { |song| song.speed == "fast" }.map { |song| "#{song.title} is fast inside a set, so TIME IN SET restarts there" }
            res.unshift("#{first.title} opens its set on #{first.speed}, so TIME IN SET doesn't restart") if %w[med slow].include?(first.speed)
            res
        end
    end

    private

    def built
        slots.reject { |slot| slot.id.nil? }
    end

    def segment(kind)
        name, seg = SEGMENTS[kind]
        Slot.new(kind, nil, @show.find(name), @show.find(seg))
    end

    def service_slots(items, after)
        items = items.select { |item| item[:service_position] == "during" && item[:item_type] != "header" }
        sermon = items.index { |item| kind(item) == :sermon }
        raise "The plan has no Sermon item, so its set can't be told from its altar songs" if sermon.nil?
        items = items.first(sermon)
        after.each { |name, other| move(items, name, other) }
        items.chunk_while { |a, b| kind(a) == kind(b) && kind(a) != :song }.map do |first, *|
            kind(first) == :song ? Slot.new(:song, first[:title]) : segment(kind(first))
        end
    end

    def kind(item)
        return :song if item[:item_type] == "song" || item[:title].match?(/\bworship song\b/i)
        return :video if item[:item_type] == "media" || item[:title].match?(/\bvideos?\b/i)
        item[:title].match?(/\bsermon\b/i) ? :sermon : :prelim
    end

    def move(items, name, other)
        songs = items.select { |item| kind(item) == :song }
        song = match(songs, name)
        target = match(songs, other)
        raise "#{name} can't go after itself" if song.equal?(target)
        items.delete_if { |item| item.equal?(song) }
        items.insert(items.index { |item| item.equal?(target) } + 1, song)
    end

    def fill(name, look)
        palette, _, speed = look.rpartition(":")
        raise "#{name} needs Palette:fast, med or slow, not #{look}" unless SPEEDS.key?(speed)
        slot = match(slots.select(&:song?), name)
        slot.id = @show.find(palette)
        slot.seg = @show.find(SPEEDS[speed])
        slot.speed = speed
    end

    def match(songs, name)
        wanted = Flow.plain(name)
        found = songs.select { |song| Flow.plain(song[:title]) == wanted }
        found = songs.select { |song| Flow.plain(song[:title]).include?(wanted) || wanted.include?(Flow.plain(song[:title])) } if found.empty?
        raise "#{name} matches #{found.size} of: #{songs.map { |song| song[:title] }.join(", ")}" unless found.size == 1
        found.first
    end

    def check
        built.group_by(&:id).each do |id, same|
            name = @show.name(id)
            raise "#{name} can't be two speeds in one service, give one song another palette" if same.map(&:seg).uniq.size > 1
            raise "#{name} has no SEGMENT CONFIG cue, so it can't be a slot" unless @show.segment_config?(id)
            raise "CUELIST SETUP in #{name} selects another cuelist" unless @show.selects_itself?(id)
        end
    end
end
