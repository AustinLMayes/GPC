require "onyx"
require_relative "../macros"

class Show < Onyx::Live::Show
    PAGE = 6
    LAST_X = 20
    CUELIST_SETUP = 100
    SEGMENT_CONFIG = 200

    RELEASE = /\ARELEASE IntList (\d+)\z/

    def self.releases(ids)
        ids.each_cons(2).reject { |before, id| before == id }.group_by(&:last).transform_values { |pairs| pairs.map(&:first).uniq }
    end

    def rows(page = PAGE)
        super
    end

    def slots
        rows.except(LAST_X).sort.to_h
    end

    def segments
        rows.values.uniq.select { |id| segment_config?(id) }
    end

    def segment_config?(id)
        cue?(id, SEGMENT_CONFIG)
    end

    def macros(id, cue_id = SEGMENT_CONFIG)
        super
    end

    def selects_itself?(id)
        macros(id, CUELIST_SETUP) == [Onyx::Macro.select(id), Onyx::Macro.select_main(id)].map(&:to_s)
    end

    def stale_releases
        slots.each_cons(2).reject do |(_, before), (_, id)|
            before == id || (segment_config?(id) && macros(id).include?(Macros.release(before)))
        end.map { |_, (x, _)| x }
    end

    def snapshot(ids, page = PAGE)
        super
    end
end
