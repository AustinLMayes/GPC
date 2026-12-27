require "fileutils"
require "json"
require "time"
require_relative "flow"

class Week
    DIR = File.expand_path("~/.local/state/gpc/weeks")
    LONGEST_SERVICE = 3 * 3600

    attr_reader :starts_at, :speeds, :ends_at

    def self.save(sheet, slots, dir = DIR)
        speeds = slots.select(&:song?).to_h { |slot| [slot.title, slot.speed] }
        return if speeds.values.none?
        FileUtils.mkdir_p(dir)
        path = File.join(dir, "#{sheet[:id]}.json")
        # sort_date is the church's local time with a Z on the end
        File.write(path, JSON.pretty_generate(starts_at: sheet[:sort_date].delete_suffix("Z"), speeds: speeds))
        path
    end

    def self.find(now, dir = DIR)
        weeks = Dir[File.join(dir, "*.json")].map { |path| JSON.parse(File.read(path)) }.map { |data| new(Time.parse(data["starts_at"]), data["speeds"]) }
        weeks.select { |week| week.starts_at.to_date == now.to_date && now < week.ends_at }.min_by(&:starts_at)
    end

    def self.speeds(plan_id, dir = DIR)
        path = File.join(dir, "#{plan_id}.json")
        File.exist?(path) ? JSON.parse(File.read(path))["speeds"] : {}
    end

    def initialize(starts_at, speeds = {}, ends_at = starts_at + LONGEST_SERVICE)
        @starts_at = starts_at
        @speeds = speeds
        @ends_at = ends_at
    end

    def song(document)
        speeds.keys.select { |title| Flow.plain(document).include?(Flow.plain(title)) }.max_by(&:size)
    end
end
