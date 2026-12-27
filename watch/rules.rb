require_relative "../page6/week"

class Rules
    Alert = Struct.new(:at, :rule, :what)

    LEAD = 5 * 60
    SCRIPTURE_WAIT = 60
    SPEED_WAIT = 20
    HAND_WAIT = 10
    LOST_WAIT = 60
    SIDES_WAIT = 60
    LAV_WAIT = 20
    GROUPS_WAIT = 60
    SILENT_WAIT = 20
    SAME_MOMENT = 2
    SILENCE = -50.0

    CG_INPUTS = [8, 10]
    LAV = "ch 33"
    GROUPS = { "VOX" => ["dca 6", "mgrp 2"], "BAND" => ["dca 7", "mgrp 1"] }

    HOUSES = { "HOUSE - Fast Song" => "fast", "HOUSE - Mid Song" => "med", "HOUSE - Slow Song" => "slow" }
    SPEEDS = Flow::SPEEDS.invert
    SPOKEN = { "fast" => "fast", "med" => "medium", "slow" => "slow" }
    LOST = {
        onyx: "The service watcher can't see the lights. Fix: check the lighting PC is on and Onyx is running",
        propres: "The service watcher can't see ProPresenter or Companion. Fix: check CG 2 is on and online",
        page: "The service watcher can't read lighting page 6. Fix: check the lighting PC is on and Onyx is running",
        atem: "The service watcher can't see the ATEM. Fix: check the ATEM is on and online",
        wing: "The service watcher can't see the Wing. Fix: check the Wing is on and online"
    }
    OFF_BEFORE_SERVICE = %i[atem wing]

    def initialize(week, silence = SILENCE)
        @week = week
        @silence = silence
        @mutes = {}
        @waiting = {}
        @baseline = {}
        @told = {}
    end

    def event(at, source, line)
        alerts = tick(at)
        stamp, text = line.match(/\A(\d\d:\d\d:\d\d(?:\.\d)?) (.+)/)&.captures
        case text
        when nil then return alerts
        when "connected" then connected(source)
        when "lost" then lost(at, source)
        else
            onyx(at, stamp, text) if source == :onyx
            propres(at, text) if source == :propres
            atem(at, text) if source == :atem
            wing(text) if source == :wing
        end
        alerts + tick(at)
    end

    def page(at, show)
        return [] if at >= @week.starts_at
        stale = show.stale_releases
        fresh = stale - @told.fetch(:page, [])
        @told[:page] = stale
        return [] if fresh.empty?
        what = stale.one? ? "slot #{stale.first} doesn't" : "slots #{stale[0..-2].join(", ")} and #{stale.last} don't"
        [Alert.new(at, :page, "Lighting page 6 #{what} release the slot before. Fix: run onyx page 6 releases")]
    end

    def tick(at)
        due = @waiting.select { |_, (time, _)| time <= at }.sort_by { |_, (time, _)| time }
        due.filter_map do |rule, (time, check)|
            @waiting.delete(rule)
            what = check.call
            Alert.new(time, rule, what) unless what.nil?
        end
    end

    private

    def wait(rule, time, &check)
        @waiting[rule] = [time, check]
    end

    def live?(at)
        at.between?(@week.starts_at - LEAD, @week.ends_at) && @seg != "SEG - PostX"
    end

    def connected(source)
        @baseline.delete(source)
        @waiting.delete(source)
        @told.delete(source)
    end

    def forget(source)
        @mutes.clear if source == :wing
        return if source != :atem
        @sides = nil
        %i[silent no_sound unreadable].each { |rule| @waiting.delete(rule) }
    end

    def lost(at, source)
        forget(source)
        return if @told[source] || @waiting.key?(source) || !LOST.key?(source)
        due = at + LOST_WAIT
        due = [due, @week.starts_at - LEAD].max if OFF_BEFORE_SERVICE.include?(source)
        wait(source, due) do
            next if OFF_BEFORE_SERVICE.include?(source) && !live?(due)
            @told[source] = true
            LOST[source]
        end
    end

    def onyx(at, stamp, text)
        @baseline[:onyx] ||= stamp
        name = text[/\AON +\d+ (.+?) \|/, 1]
        return if name.nil? || stamp == @baseline[:onyx]
        return segment(at, name) if name.start_with?("SEG - ")
        return press(at) if name == "COMP - PRESS"
        house(at, name) if name.start_with?("HOUSE - ")
    end

    def segment(at, name)
        @seg = name
        @seg_at = at
        @waiting.delete(:hand_set)
        check_speed(at)
        welcome(at) if name == "SEG - Prelim"
        sermon(at) if name == "SEG - Sermon"
    end

    def welcome(at)
        return if @welcomed || !live?(at)
        @welcomed = true
        check_sides(at, "welcome")
    end

    def sermon(at)
        check_scripture(at)
        check_sides(at, "sermon")
        check_lav(at)
        check_groups(at)
    end

    def house(at, name)
        @house = name
        return if !HOUSES.key?(name) || !live?(at) || (@seg_at && at - @seg_at <= SAME_MOMENT)
        wait(:hand_set, at + HAND_WAIT) do
            speed = HOUSES[@house]
            next if speed.nil?
            "House lights went to #{SPOKEN[speed]} by hand, so the stage display got no press. #{refire(speed)}"
        end
    end

    def press(at)
        return if @companion != "down" || @told[:companion]
        @told[:companion] = true
        wait(:companion, at) { "Lighting pressed a Companion button but Companion isn't running on CG 2. Fix: open Companion on CG 2" }
    end

    def atem(at, text)
        case text
        when /\Aaux3 (\d+)/ then @sides = $1.to_i
        when /\Aaudio program (\S+) wing (\S+)/ then sound(at, $1.to_f, $2)
        when "audio unreadable" then unreadable(at)
        end
    end

    def wing(text)
        strip, state = text.match(/\A((?:ch|dca|mgrp) \d+) .* ?mute (on|off)\z/)&.captures
        @mutes[strip] = state == "on" if strip
    end

    def sound(at, program, feed)
        @waiting.delete(:unreadable)
        @feed = feed
        return heard_sound if program >= @silence
        return check_sound(at, :silent) if live?(at)
        check_sound(at, :no_sound) unless @sound_checked
    end

    def heard_sound
        @sound_checked = true
        @waiting.delete(:silent)
        @waiting.delete(:no_sound)
        @told.delete(:silent)
    end

    def check_sound(at, rule)
        return if @told[rule] || @waiting.key?(rule)
        wait(rule, at + SILENT_WAIT) do
            next if rule == :silent && !live?(at + SILENT_WAIT)
            @told[rule] = true
            next "The ATEM has no program sound, but the Wing feed is reaching it. Fix: check the ATEM audio mixer" if @feed != "none" && @feed.to_f >= @silence
            "The ATEM has no program sound, so the stream is silent. Fix: check the Wing ATEM matrix and the audio interface"
        end
    end

    def unreadable(at)
        return if @told[:unreadable] || @waiting.key?(:unreadable)
        wait(:unreadable, at + LOST_WAIT) do
            @told[:unreadable] = true
            "The service watcher can't read the ATEM sound levels. Fix: listen to the stream yourself"
        end
    end

    def propres(at, text)
        case text
        when /\Acg2 companion (\w+)/
            @companion = $1
            @told.delete(:companion) if @companion == "up"
        when /\Acg2 look\/current/
            @look = name_in(text)
            @told.delete(:scripture) if scripture?
            @waiting.delete(:scripture) if scripture?
        when /\Acg2 presentation\/slide_index/
            document(at, name_in(text))
        end
    end

    def name_in(text)
        text[/"(?:id|presentation_id)":\{"name":"([^"]+)"/, 1]
    end

    def document(at, name)
        return if name == @document
        @document = name
        @document_at = at
        check_speed(at)
        check_scripture(at) if sermon_document?
    end

    def sermon_document?
        @document.to_s.start_with?("_SERMON")
    end

    def scripture?
        @look == "SCRIPTURE"
    end

    def check_scripture(at)
        return if !live?(at) || scripture? || @told[:scripture] || @waiting.key?(:scripture)
        wait(:scripture, at + SCRIPTURE_WAIT) do
            next unless sermon_document? || @seg == "SEG - Sermon"
            @told[:scripture] = true
            next "The sermon is up but the watcher can't read the CG 2 look. Fix: check CG 2 is on the Scripture look" if @look.nil?
            "The sermon is up but CG 2 is on the #{@look.capitalize} look. Fix: set the Scripture look on CG 2"
        end
    end

    def check_sermon(at, rule, delay)
        return if !live?(at) || @told[rule]
        wait(rule, at + delay) do
            next if @seg != "SEG - Sermon"
            what = yield
            @told[rule] = true if what
            what
        end
    end

    def check_sides(at, part)
        return if at.month != 12 || !live?(at)
        segment = @seg
        wait(:sides, at + SIDES_WAIT) do
            next if @seg != segment || @sides.nil? || CG_INPUTS.include?(@sides)
            "The #{part} is up but the side screens aren't on CG. Fix: run the CG 1 to sides macro on the ATEM"
        end
    end

    def check_lav(at)
        check_sermon(at, :lav, LAV_WAIT) { "The sermon is up but LAV 1 is muted. Fix: unmute LAV 1 on the Wing" if @mutes[LAV] }
    end

    def check_groups(at)
        check_sermon(at, :groups, GROUPS_WAIT) do
            open = GROUPS.select { |_, strips| strips.all? { |strip| @mutes[strip] == false } }.keys.join(" and ")
            "The sermon is up with #{open} still open. Fix: mute #{open} on the Wing" unless open.empty?
        end
    end

    def check_speed(at)
        return unless live?(at)
        wait(:speed, at + SPEED_WAIT) do
            next if @document_at.nil? || @seg_at.nil? || @document_at < @seg_at - SPEED_WAIT
            song = @week.song(@document.to_s)
            planned = @week.speeds[song]
            fired = SPEEDS[@seg]
            next if planned.nil? || fired.nil? || planned == fired || @told[:speed] == [song, @seg_at]
            @told[:speed] = [song, @seg_at]
            "#{song} is planned #{SPOKEN[planned]} but lighting is on #{SPOKEN[fired]}. #{refire(planned)}"
        end
    end

    def refire(speed)
        "Fix: fire the #{speed.capitalize} Song segment"
    end
end
