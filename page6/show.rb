require "onyx"
require_relative "../macros"

class Show
    PAGE = 6
    LAST_X = 20
    CUELIST_SETUP = 100
    SEGMENT_CONFIG = 200

    RELEASE = /\ARELEASE IntList (\d+)\z/

    attr_reader :data, :rows

    def self.releases(ids)
        ids.each_cons(2).reject { |before, id| before == id }.group_by(&:last).transform_values { |pairs| pairs.map(&:first).uniq }
    end

    def initialize(data)
        @data = data
        @rows = data["MatrixV2"].map { |row| Onyx::Matrix.from_row(row) }.to_h { |m| [m.matrix_pos_x, m.matrix_cue_list_id] }
        @cuelists = data["CueListsV3"].map { |row| Onyx::Cuelist.from_row(row) }.to_h { |c| [c.cue_list_id, c] }
        @cues = data["CueValuesV3"].map { |row| Onyx::Cue.from_row(row) }.to_h { |c| [[c.cue_list_id, c.cue_id], c] }
    end

    def slots
        rows.except(LAST_X).sort.to_h
    end

    def find(ident)
        found = @cuelists.keys.select { |id| name(id) == ident || number(id) == ident }
        raise "Cuelist not found: #{ident}" if found.empty?
        raise "#{ident} is more than one cuelist, use a number: #{found.map { |id| number(id) }.join(", ")}" if found.size > 1
        found.first
    end

    def exists?(id)
        @cuelists.key?(id)
    end

    def name(id)
        exists?(id) ? @cuelists[id].cue_list_name : "#{id} (deleted)"
    end

    def number(id)
        raise "Cuelist #{id} isn't in the show" unless exists?(id)
        format("%g", @cuelists[id].vis_cue_list_id / 10000.0)
    end

    def segment_config?(id)
        @cues.key?([id, SEGMENT_CONFIG])
    end

    def segment_row(id)
        cue(id, SEGMENT_CONFIG).row
    end

    def macros(id)
        lines(cue(id, SEGMENT_CONFIG))
    end

    def selects_itself?(id)
        lines(cue(id, CUELIST_SETUP)) == ["SELECT IntList #{id}", "SELECTMAIN IntList #{id}"]
    end

    def macros_match?(id, lines, exact: false)
        return macros(id).sort == lines.sort if exact
        [macros(id), lines].map { |l| l.reject { |line| dead_release?(line) }.sort }.uniq.size == 1
    end

    def stale_releases
        slots.each_cons(2).reject do |(_, before), (_, id)|
            before == id || (segment_config?(id) && macros(id).include?(Macros.release(before)))
        end.map { |_, (x, _)| x }
    end

    def snapshot(ids)
        ids = (ids + rows.values).uniq
        data.merge(%w[CueListsV3 CueValuesV3].to_h { |table| [table, data[table].select { |row| ids.include?(row["CueListId"]) }] })
    end

    private

    def lines(cue)
        cue.macro_data.to_s.split("\n").map(&:strip)
    end

    def cue(id, cue_id)
        @cues[[id, cue_id]] || raise("#{name(id)} has no cue #{cue_id / 10000.0}")
    end

    def dead_release?(line)
        id = line[RELEASE, 1]
        !id.nil? && !exists?(id.to_i)
    end
end
