require "time"
require_relative "song_watch"

module PlanDiff
    extend self

    Line = Struct.new(:text, :push)

    PRODUCTION = /\A(audio|visuals|cams)\b|sound|light|propresenter|video|camera/i
    A_COPY = 5
    A_FEW = 3
    LONGEST_NOTE = 160

    def lines(before, after, announced: {})
        pairs, removed, added = match(before[:items], after[:items]) { |item| [plain(item[:title]), item[:item_type]] }
        known = pairs.map { |_, new| plain(new[:title]) }
        added_lines(after[:items], added, known, announced) + removed_lines(before[:items], removed, known, announced) +
            moved(before[:items], after[:items], pairs) + times(before[:times], after[:times]) +
            pairs.flat_map { |old, new| item(old, new, after[:items], announced) } + title(before, after) +
            notes(before[:notes], after[:notes]) + people(before[:people], after[:people])
    end

    private

    def match(before, after)
        ids = after.to_h { |entry| [entry[:id], entry] }
        same, removed = before.partition { |entry| ids.key?(entry[:id]) }
        pairs = same.map { |entry| [entry, ids[entry[:id]]] }
        added = after.reject { |entry| same.any? { |old| old[:id] == entry[:id] } }
        removed = removed.reject do |old|
            i = added.index { |entry| yield(entry) == yield(old) }
            pairs << [old, added.delete_at(i)] if i
        end
        [pairs, removed, added]
    end

    def added_lines(items, added, known, announced)
        if known.empty? && added.size >= A_COPY
            return songs_added(added, items, announced) + [Line.new("the order was added, #{added.size} items", true)]
        end

        copies, rest = split_copies(items, added, known)
        songs, others = rest.partition { |item| item[:item_type] == "song" }
        songs_added(songs, items, announced) + bunch(others, "added") +
            copies.map { |times| Line.new(times == 1 ? "the order was added again" : "the order was added #{times} more times", true) }
    end

    def removed_lines(items, removed, known, announced)
        copies, rest = split_copies(items, removed, known)
        placeholders, rest = rest.partition { |item| item[:title].match?(SongWatch::PLACEHOLDER) }
        bunch(rest, "taken out") + placeholders.map { |item| Line.new("#{item[:title]} taken out", announced == {}) } +
            copies.map { |times| Line.new(times == 1 ? "an extra copy of the order was taken out" : "#{times} extra copies of the order were taken out", true) }
    end

    def songs_added(added, items, announced)
        added.select { |item| item[:item_type] == "song" }
            .map { |item| Line.new("#{item[:title]} added, #{key_words(item)}", !announced?(item, items, announced)) }
    end

    def bunch(items, verb)
        return items.map { |item| Line.new("#{name(item)} #{verb}", true) } if items.size <= A_COPY

        [Line.new("#{items.size} items #{verb}: #{few(items)}", true)]
    end

    def split_copies(items, changed, known)
        ids = changed.map { |item| item[:id] }
        runs = items.chunk_while { |a, b| ids.include?(a[:id]) == ids.include?(b[:id]) }.select { |run| ids.include?(run.first[:id]) }
        found = runs.filter_map do |run|
            2.times { run = run.drop_while { |item| !known.include?(plain(item[:title])) }.reverse }
            titles = run.map { |item| plain(item[:title]) }
            next if titles.size < A_COPY || titles.count { |title| known.include?(title) } < titles.size * 0.6

            size = (A_COPY..titles.size).find { |n| (titles.size % n).zero? && titles.each_slice(n).uniq.one? }
            [titles.size / size, run]
        end
        [found.map(&:first), changed - found.flat_map(&:last)]
    end

    def moved(before, after, pairs)
        old_places, places = [before, after].map { |items| items.each_with_index.to_h { |item, i| [item[:id], i] } }
        now = pairs.sort_by { |old, _| old_places[old[:id]] }.map { |_, new| places[new[:id]] }
        items = (now - longest_rise(now)).sort.map { |i| after[i] }
        return [Line.new("#{items.size} items moved: #{few(items)}", true)] if items.size > A_FEW

        items.map do |item|
            place = places[item[:id]]
            Line.new("#{item[:title]} moved to #{place.zero? ? "the top" : "after #{after[place - 1][:title]}"}", true)
        end
    end

    def longest_rise(numbers)
        rises = []
        numbers.each { |n| rises << [*rises.select { |rise| rise.last < n }.max_by(&:size), n] }
        rises.max_by(&:size).to_a
    end

    def item(old, new, items, announced)
        quiet = announced?(new, items, announced)
        song = new[:item_type] == "song"
        if plain(old[:title]) != plain(new[:title])
            return [Line.new("#{old[:title]} is now #{new[:title]}#{", #{key_words(new)}" if song}", !quiet)]
        end

        said = []
        said << Line.new(key_change(old, new), !quiet) if old[:key_name] != new[:key_name]
        if old[:arrangement] != new[:arrangement]
            said << Line.new("#{new[:title]} arrangement is now #{new[:arrangement] || "not set"}", true)
        elsif old[:sequence] != new[:sequence]
            said << Line.new("#{new[:title]} verses and choruses are in a new order", true)
        end
        written = new[:notes] - old[:notes]
        said += written.map { |note| Line.new("#{new[:title]} note: #{short(note)}", song) }
        said << Line.new("a note was taken off #{new[:title]}", song) if written.empty? && old[:notes].size > new[:notes].size
        said
    end

    def announced?(item, items, announced)
        return SongWatch.song_items(items).any? { |song| song[:id] == item[:id] } if announced == :waiting

        announced.key?(item[:id]) && announced[item[:id]] == item[:key_name]
    end

    def key(name) = name.sub(/\A([A-G])b/, '\1 flat').sub(/\A([A-G])#/, '\1 sharp').sub(/m\z/, " minor")

    def key_words(item) = item[:key_name] ? "key #{key(item[:key_name])}" : "key not set"

    def key_change(old, new)
        return "#{new[:title]} key set to #{key(new[:key_name])}" if old[:key_name].nil?
        return "#{new[:title]} key was #{key(old[:key_name])} and isn't set now" if new[:key_name].nil?

        "#{new[:title]} key changed from #{key(old[:key_name])} to #{key(new[:key_name])}"
    end

    def times(before, after)
        pairs, removed, added = match(before, after) { |time| time.values_at(:type, :name) }
        pairs.flat_map { |old, new| [time_change(old, new, :starts_at, "starts"), time_change(old, new, :ends_at, "ends")].compact } +
            added.map { |time| Line.new("#{time_name(time)} added, #{day_and_clock(time[:starts_at])}", true) } +
            removed.map { |time| Line.new("#{time_name(time)} on #{day_and_clock(time[:starts_at])} was taken off", true) }
    end

    def time_change(old, new, edge, verb)
        return if old[edge] == new[edge] || new[edge].nil?
        return Line.new("#{time_name(new)} #{verb} #{day_and_clock(new[edge])}", true) if old[edge].nil?
        if local(old[edge]).to_date == local(new[edge]).to_date
            return Line.new("#{time_name(new)} #{verb} at #{clock(new[edge])} instead of #{clock(old[edge])}", true)
        end

        Line.new("#{time_name(new)} #{verb} #{day_and_clock(new[edge])} instead of #{day_and_clock(old[edge])}", true)
    end

    def time_name(time) = time[:name] || time[:type]

    def local(time) = Time.parse(time).getlocal

    def clock(time) = local(time).strftime("%-I:%M %p")

    def day_and_clock(time) = local(time).strftime("%A, %B %-d at %-I:%M %p")

    def title(before, after)
        return [] if before[:title] == after[:title]

        [Line.new(after[:title] ? "the plan is called #{after[:title]} now" : "the plan's title was taken off", false)]
    end

    def notes(before, after)
        pairs, removed, added = match(before, after) { |note| note.values_at(:category, :content) }
        changed = pairs.reject { |old, new| old.except(:id) == new.except(:id) }.map(&:last)
        { "added" => added, "changed" => changed, "taken off" => removed }.flat_map do |verb, found|
            found.map { |note| Line.new("plan note #{verb}, #{note[:category]}: #{short(note[:content])}", false) }
        end
    end

    def people(before, after)
        pairs, removed, added = match(before, after) { |person| person.values_at(:name, :team, :position) }
        pairs.flat_map { |old, new| person(old, new) } +
            added.map { |who| Line.new("#{who[:name]} added to #{spot(who)}, #{status(who) || "not confirmed yet"}", production?(who)) } +
            removed.map { |who| Line.new("#{who[:name]} taken off #{spot(who)}", production?(who)) }
    end

    def person(old, new)
        push = production?(old) || production?(new)
        said = []
        said << Line.new("#{new[:name]} moved from #{spot(old)} to #{spot(new)}", push) if spot(old) != spot(new)
        return said if old[:status] == new[:status]

        words = status(new) ? "#{status(new)} #{spot(new)}" : "hasn't confirmed #{spot(new)} any more"
        said << Line.new("#{new[:name]} #{words}", push)
    end

    def status(person) = { "C" => "confirmed", "D" => "declined" }[person[:status]]

    def production?(person) = person.values_at(:team, :position).any? { |name| name.to_s.match?(PRODUCTION) }

    def spot(person) = (person[:position] || person[:team]).to_s.sub(/\ACAMS - (?=\d)/, "Camera ").sub(/\A[A-Z]+ - /, "")

    def plain(title) = title.to_s.downcase.split.join(" ")

    def name(item) = item[:item_type] == "header" ? "#{item[:title]} section" : item[:title]

    def few(items)
        titles = items.map { |item| item[:title] }
        titles.size > A_FEW ? "#{titles.first(A_FEW).join(", ")} and #{titles.size - A_FEW} more" : titles.join(", ")
    end

    def short(text)
        line = text.to_s.split.join(" ")
        line.size > LONGEST_NOTE ? "#{line[0, LONGEST_NOTE]}..." : line
    end
end
