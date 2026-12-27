require_relative "show"
require_relative "../macros"

class Edit < Onyx::Live::Edit
    def self.restore(show, data)
        raise "The snapshot is of page #{data["page"]}, not #{Show::PAGE}" unless [nil, Show::PAGE].include?(data["page"])
        saved = show.saved(data)
        ids = data["CueValuesV3"].map { |cue| cue["CueListId"] }.uniq.select { |id| saved.segment_config?(id) }
        new(show, saved.rows, ids.to_h { |id| [id, saved.macros(id)] })
    end

    def self.releases(show)
        ids = show.slots.values
        before = Show.releases(ids)
        macros = ids.uniq.drop(1).select { |id| show.segment_config?(id) }.to_h do |id|
            [id, show.macros(id).grep_v(Show::RELEASE) + before.fetch(id, []).map { |other| Macros.release(other) }]
        end
        new(show, show.rows, macros, exact: true)
    end

    def initialize(show, rows, macros, exact: false)
        super(show, Show::PAGE, rows, macros.transform_keys { |id| [id, Show::SEGMENT_CONFIG] }, exact: exact)
    end

    def segments
        macros.transform_keys(&:first)
    end

    def changed_segments
        changed_macros.transform_keys(&:first)
    end
end
