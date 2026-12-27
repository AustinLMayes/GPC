gem "minitest", "< 6"
ENV["MT_NO_PLUGINS"] = "1"
require "minitest/autorun"
require "json"
require "rbconfig"
require "tmpdir"
require_relative "../watch/feed"
require_relative "../watch/rules"

class ServiceWatchTest < Minitest::Test
    FIXTURES = File.join(__dir__, "fixtures")
    DAY = "2026-12-27"
    START = Time.parse("#{DAY} 10:00")
    BY_HAND = { "Thats My King" => "fast", "Battle Belongs" => "fast", "All My Worship" => "med", "Always On Time" => "slow" }
    LYRICS = 'cg2 look/current {"id":{"name":"LYRICS","index":0},"screens":[]}'
    SCRIPTURE = 'cg2 look/current {"id":{"name":"SCRIPTURE","index":1},"screens":[]}'

    def at(clock)
        Time.parse("#{DAY} #{clock}")
    end

    def service
        lines = %i[onyx propres].flat_map do |source|
            File.readlines("#{FIXTURES}/#{source}-#{DAY}.txt", chomp: true).map { |line| [at(line.split.first), source, line] }
        end
        lines.each_with_index.sort_by { |line, i| [line.first, i] }.map(&:first)
    end

    def alerts(lines, speeds = {})
        rules = Rules.new(Week.new(START, speeds))
        lines.flat_map { |line| rules.event(*line) } + rules.tick(at("13:00"))
    end

    def told(lines, speeds = {})
        alerts(lines, speeds).map { |alert| [alert.at.strftime("%H:%M:%S"), alert.rule] }
    end

    def onyx(clock, name)
        [[at(clock), :onyx, "#{clock} ON   1 #{name} | cue '1 Cue 1' lvl 255"]]
    end

    def propres(clock, text)
        [[at(clock), :propres, "#{clock} #{text}"]]
    end

    def document(clock, name)
        propres(clock, %(cg2 presentation/slide_index {"presentation_index":{"index":0,"presentation_id":{"name":"#{name}","index":8}}}))
    end

    def baseline
        onyx("09:00:00.0", "HOUSE - Fast Song") + propres("09:00:00", LYRICS)
    end

    def show(name)
        Show.new(JSON.parse(File.read("#{FIXTURES}/#{name}.json")))
    end

    def test_the_replay_flags_the_hand_set_house_and_the_missed_look_and_nothing_else
        assert_equal [["10:21:50", :hand_set], ["10:28:13", :hand_set], ["10:34:16", :scripture]], told(service)
    end

    def test_the_replay_flags_songs_that_ran_at_the_wrong_speed
        speeds = told(service, BY_HAND).select { |_, rule| rule == :speed }
        assert_equal %w[10:19:01 10:24:06], speeds.map(&:first)
        assert_equal 5, told(service, BY_HAND).size
    end

    def test_songs_at_their_own_speed_are_clean
        page = BY_HAND.merge("All My Worship" => "fast", "Always On Time" => "med")
        assert_equal told(service), told(service, page)
    end

    def test_a_segment_split_over_two_reads_is_not_hand_set
        assert_empty told(baseline + onyx("10:05:00.0", "HOUSE - Mid Song") + onyx("10:05:00.3", "SEG - Med Song"))
        assert_empty told(baseline + onyx("10:05:00.0", "SEG - Med Song") + onyx("10:05:00.3", "HOUSE - Mid Song"))
    end

    def test_two_quick_hand_moves_are_one_alert
        assert_equal [["10:05:14", :hand_set]], told(baseline + onyx("10:05:00.0", "HOUSE - Mid Song") + onyx("10:05:04.0", "HOUSE - Slow Song"))
    end

    def test_rehearsal_and_after_postx_are_quiet
        assert_empty told(baseline + onyx("09:30:00.0", "HOUSE - Mid Song") + document("09:31:00", "_SERMON - SUNDAY"))
        assert_empty told(baseline + onyx("11:40:00.0", "SEG - PostX") + onyx("11:50:00.0", "HOUSE - Mid Song"))
    end

    def test_scripture_inside_a_minute_is_clean_and_stays_clean_at_the_altar
        sermon = baseline + document("10:40:00", "_SERMON - SUNDAY") + onyx("10:40:10.0", "SEG - Sermon") + propres("10:40:55", SCRIPTURE)
        assert_empty told(sermon + propres("11:20:00", LYRICS) + document("11:21:00", "Always On Time - Elevation Worship"))
    end

    def test_scripture_is_checked_from_either_trigger_and_told_once
        assert_equal [["10:41:00", :scripture]], told(baseline + onyx("10:40:00.0", "SEG - Sermon"))
        assert_equal [["10:41:00", :scripture]], told(baseline + document("10:40:00", "_SERMON - SUNDAY") + onyx("10:44:00.0", "SEG - Sermon"))
    end

    def test_a_sermon_document_taken_down_again_is_clean
        assert_empty told(baseline + document("10:20:00", "_SERMON - SUNDAY") + document("10:20:05", "Battle Belongs - Phil Wickham"))
    end

    def test_slow_lyrics_are_not_judged_as_the_last_song
        songs = onyx("10:05:00.0", "SEG - Fast Song") + document("10:05:02", "Battle Belongs - Phil Wickham") + onyx("10:12:00.0", "SEG - Med Song")
        assert_empty told(baseline + songs + document("10:12:40", "All My Worship - Saddleback Worship"), BY_HAND)
    end

    def test_a_press_with_companion_closed_is_told_once_until_it_opens
        first, second = %w[09:05:00.0 09:06:00.0].map { |clock| onyx(clock, "COMP - PRESS") }
        down = propres("09:00:00", "cg2 companion down")
        assert_empty told(baseline + first)
        assert_empty told(baseline + propres("09:00:00", "cg2 companion up") + first)
        assert_equal [["09:05:00", :companion]], told(baseline + down + first + second)
        reopened = propres("09:05:30", "cg2 companion up") + propres("09:05:40", "cg2 companion down")
        assert_equal 2, told(baseline + down + first + reopened + second).size
    end

    def test_a_lost_feed_is_told_after_a_minute_unless_it_comes_back
        lost = [[at("10:05:00"), :onyx, "10:05:00 lost"]]
        assert_equal [["10:06:00", :onyx]], told(baseline + lost)
        back = [[at("10:05:30"), :onyx, "10:05:30 connected"]] + onyx("10:05:30.2", "HOUSE - Mid Song")
        assert_empty told(baseline + lost + back)
        assert_equal [["10:07:10", :hand_set]], told(baseline + lost + back + onyx("10:07:00.0", "HOUSE - Slow Song"))
    end

    def test_stale_releases_are_told_once_before_the_service
        ran = show("page6-2026-12-27-by-hand")
        assert_equal [3, 4, 5, 6, 7, 8], ran.stale_releases
        rules = Rules.new(Week.new(START))
        assert_equal ["Lighting page 6 slots 3, 4, 5, 6, 7 and 8 don't release the slot before. Fix: run onyx page 6 releases"],
                     rules.page(at("09:00"), ran).map(&:what)
        assert_empty rules.page(at("09:05"), ran)
        assert_empty Rules.new(Week.new(START)).page(at("10:01"), ran)
    end

    def test_a_page_built_by_onyx_page6_has_no_stale_releases
        assert_empty show("page6-2026-12-27-live").stale_releases
    end

    def test_every_alert_reads_aloud_and_has_a_fix
        words = alerts(service, BY_HAND).map(&:what) + Rules::LOST.values
        words.each { |what| assert_match(/\A[A-Za-z0-9 ,.']+\. Fix: [A-Za-z0-9 ]+\z/, what) }
    end

    def test_the_week_keeps_the_speeds_onyx_page6_was_given
        items = JSON.parse(File.read("#{FIXTURES}/plan-#{DAY}.json"), symbolize_names: true)[:items]
        page = show("page6-2026-12-27-live")
        sheet = { id: "86380456", sort_date: "2026-12-27T10:00:00Z" }
        Dir.mktmpdir do |dir|
            assert_nil Week.save(sheet, Flow.new(page, items).slots, dir)
            Week.save(sheet, Flow.new(page, items, songs: { "Always On Time" => "Red/Purple:slow" }).slots, dir)
            week = Week.find(at("08:00"), dir)
            assert_equal [START, "slow"], [week.starts_at, week.speeds["Always On Time"]]
            assert_equal "Thats My King", week.song("That's My King - CeCe Winans")
            assert_nil Week.find(at("13:30"), dir)
            assert_equal week.speeds, Week.speeds("86380456", dir)
            assert_empty Week.speeds("1", dir)
        end
    end

    def test_a_feed_says_connected_on_the_first_heartbeat_and_lost_when_it_ends
        seen = []
        feed = Feed.new(:onyx, [RbConfig.ruby, "-e", "eval STDIN.read"], "puts '', '10:00:00 a', ''") { |_, line| seen << line }
        rounds = 0
        feed.define_singleton_method(:sleep) { |_| raise StopIteration if (rounds += 1) == 2 }
        feed.run
        assert_equal %w[connected a lost connected a lost], seen.map { |line| line.split(" ", 2).last }
    end
end
