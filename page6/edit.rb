require_relative "show"

class Edit
    class Mismatch < StandardError; end

    attr_reader :rows

    def initialize(show, rows, macros)
        @show = show
        @rows = rows
        @macros = macros
        ids.each { |id| show.number(id) }
        bad = macros.values.flatten.grep_v(/\A[\w %.-]+\z/)
        raise "Unexpected macro: #{bad.first}" if bad.any?
    end

    def self.restore(show, data)
        raise "The snapshot is of #{data["show"]}, the live show is #{show.data["show"]}" unless data["show"] == show.data["show"]
        saved = Show.new(data)
        ids = data["CueValuesV3"].map { |cue| cue["CueListId"] }.uniq.select { |id| saved.segment_config?(id) }
        new(show, saved.rows, ids.to_h { |id| [id, saved.macros(id)] })
    end

    def ids
        (rows.values + @macros.keys).uniq
    end

    def empty?
        stages.empty?
    end

    def removes
        @show.rows.reject { |x, id| rows[x] == id }
    end

    def adds
        rows.reject { |x, id| @show.rows[x] == id }.sort.to_h
    end

    def changed_macros
        @macros.reject { |id, lines| @show.macros_match?(id, lines) }
    end

    def stages
        kept = @show.rows.except(*removes.keys)
        [
            [removes.keys.map { |x| remove_line(x) }, ->(live) { check_rows(live, kept) }],
            [adds.map { |x, id| add_line(x, id) }, ->(live) { check_rows(live, rows) }],
            [changed_macros.map { |id, lines| macro_line(id, lines) }, method(:verify)]
        ].reject { |lines, _| lines.empty? }
    end

    def verify(live)
        check_rows(live, rows)
        id, lines = @macros.find { |id, lines| !live.macros_match?(id, lines) }
        raise Mismatch, "#{live.name(id)} has #{live.macros(id).join(", ")}, expected #{lines.join(", ")}" unless id.nil?
    end

    def restore_lines
        (1..Show::LAST_X).map { |x| remove_line(x) } + rows.sort.map { |x, id| add_line(x, id) } + @macros.map { |id, lines| macro_line(id, lines) }
    end

    private

    def check_rows(live, wanted)
        x = (live.rows.keys | wanted.keys).sort.find { |pos| live.rows[pos] != wanted[pos] }
        return if x.nil?
        has, wants = [live.rows[x], wanted[x]].map { |id| id.nil? ? "nothing" : live.name(id) }
        raise Mismatch, "x#{x} has #{has}, expected #{wants}"
    end

    def remove_line(x)
        "Remove-Button #{Show::PAGE} #{x}"
    end

    def add_line(x, id)
        "Add-Button #{Show::PAGE} #{x} #{@show.number(id)}"
    end

    def macro_line(id, lines)
        "Set-Macro #{id} #{@show.segment_row(id)} #{lines.map { |line| "'#{line}'" }.join(",")}"
    end
end
