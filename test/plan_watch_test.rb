ENV["TZ"] = "America/Chicago"
gem "minitest", "< 6"
ENV["MT_NO_PLUGINS"] = "1"
require "minitest/autorun"
require "tmpdir"
require_relative "saved_plan"
require_relative "../pco/plan_watch"

class PlanWatchTest < Minitest::Test
    include SavedPlan

    NOW = Time.parse("2026-12-30T20:00:00-06:00")
    TYPES = "services/v2/service_types"
    SERVICE = "233555442"

    class Board
        attr_reader :told
        attr_accessor :up, :down

        def initialize = @told = []

        def up?(_thread) = up

        def tell(*card)
            raise "ax tell failed" if down
            @told << card
        end
    end

    def setup
        @state = File.join(Dir.mktmpdir, "gpc", "plan-watch.json")
        @plan = saved
        @board = Board.new
        @listed = true
        @announced = {}
    end

    def teardown
        super
        FileUtils.rm_rf(File.dirname(@state, 2))
    end

    def look(now: NOW, changed: {}, **options)
        times = @plan["plan_times"]["data"]
        listed = @plan["plan"]["data"].merge("relationships" => { "plan_times" => { "data" => times.map { |time| time.slice("type", "id") } } })
        answer_with(replies(@plan).merge(
            TYPES => { "data" => [{ "id" => TYPE, "attributes" => { "name" => "Sunday AM Service" } }] },
            "#{TYPES}/#{TYPE}/plans" => { "data" => @listed ? [listed] : [], "included" => times }
        ).merge(changed))
        watch = PlanWatch.new(@state, @announced, @board, now: now, **options)
        @out, = capture_io { watch.run }
        watch
    end

    def told = @board.told.map { |_, what, _, push| [what, push] }

    def items = @plan["items"]["data"]

    def item(title) = items.find { |i| i["attributes"]["title"] == title }["attributes"]

    def kept = JSON.parse(File.read(@state), symbolize_names: true)

    def empty = { "data" => [], "included" => [], "meta" => { "total_count" => 0 } }

    def take_out(title)
        items.reject! { |i| i["attributes"]["title"] == title }
        @plan["items"]["meta"]["total_count"] = items.size
    end

    def test_the_first_look_says_nothing_and_neither_does_the_same_plan_again
        look
        look
        assert_empty told
        assert_equal 50, kept.first[:copy][:items].size
        assert_includes @out, "Sunday: no change"
        assert_equal 0o600, File.stat(@state).mode & 0o777
    end

    def test_a_change_is_told_once_with_the_day_first
        look
        item("You Deserve The Glory")["key_name"] = "Db"
        look
        look
        assert_equal [["Sunday: You Deserve The Glory key set to D flat", true]], told
        assert_equal "plan/#{ID}", @board.told.first.first
    end

    def test_everything_in_one_look_is_one_card_with_what_pushes_first
        look
        @plan["team_members"]["data"].find { |p| p["attributes"]["team_position_name"] == "Drums" }["attributes"].merge!("status" => "D", "name" => "Avery Ash")
        item("You Deserve The Glory")["key_name"] = "Db"
        item("None Like Jehovah")["key_name"] = "B"
        item("Only King Forever")["key_name"] = "D"
        look
        what = "Sunday: Only King Forever key changed from C to D; None Like Jehovah key changed from A to B; " \
               "You Deserve The Glory key set to D flat; 1 more change"
        assert_equal [[what, true]], told
        assert_includes @board.told.first[2], "- Avery Ash declined Drums"
    end

    def test_a_change_nobody_needs_a_push_for_is_a_card_only
        look
        item("Welcome")["description"] = "Greet the kids"
        look
        assert_equal [["Sunday: Welcome note: Greet the kids", false]], told
    end

    def test_a_card_still_up_keeps_its_earlier_changes_and_a_cleared_one_doesnt
        look
        item("You Deserve The Glory")["key_name"] = "Db"
        look
        @board.up = true
        item("You Deserve The Glory")["key_name"] = "D"
        look
        assert_equal "- You Deserve The Glory key changed from D flat to D\n\nBefore that:\n\n- You Deserve The Glory key set to D flat", @board.told.last[2]
        @board.up = false
        item("You Deserve The Glory")["key_name"] = "E"
        look
        assert_equal "- You Deserve The Glory key changed from D to E", @board.told.last[2]
    end

    def test_a_section_that_comes_back_empty_keeps_the_last_good_copy_and_the_rest_is_still_checked
        look
        good = kept.first[:copy]
        %w[items plan_times team_members].each do |part|
            count = { "items" => "items_count", "team_members" => "plan_people_count" }[part]
            @plan = saved
            @plan["plan"]["data"]["attributes"][count] = 0 if count
            item("You Deserve The Glory")["key_name"] = "Db" unless part == "items"
            @board.told.clear
            @listed = false
            look(changed: { "#{PLAN}/#{part}" => empty })
            assert_equal part == "items" ? [] : [["Sunday: You Deserve The Glory key set to D flat", true]], told, part
            assert_equal good[:people], kept.first[:copy][:people]
            assert_equal good[:times], kept.first[:copy][:times]
            assert_equal 50, kept.first[:copy][:items].size
            File.write(@state, JSON.generate([{ copy: good, said: [] }]))
        end
    end

    def test_a_reply_that_disagrees_with_the_plans_own_count_is_a_failed_read
        look
        good = File.read(@state)
        [empty, saved["items"].merge("data" => []), ->(_) { raise Faraday::TimeoutError }].each do |reply|
            assert look(changed: { "#{PLAN}/items" => reply }).failed
        end
        assert_empty told
        assert_equal good, File.read(@state)
    end

    def test_a_long_plan_is_read_to_the_last_page
        all = items
        pages = ->(params) { @plan["items"].merge("data" => all.drop(params[:offset]).first(20)) }
        look(changed: { "#{PLAN}/items" => pages })
        assert_equal 50, kept.first[:copy][:items].size
    end

    def test_no_plans_listed_is_not_every_plan_gone
        look
        @listed = false
        look
        assert_empty told
        assert_equal [ID], kept.map { |entry| entry[:copy][:plan_id] }
    end

    def test_a_deleted_plan_is_said_once
        look
        @listed = false
        gone = ->(_) { raise PCO::API::Errors::NotFound.allocate }
        2.times { look(changed: { PLAN => gone }) }
        assert_equal [["Sunday: the whole plan was deleted", true]], told
        assert_empty kept
    end

    def test_a_service_moved_out_of_the_ten_days_is_still_told
        look
        @listed = false
        time = @plan["plan_times"]["data"].find { |t| t["id"] == SERVICE }["attributes"]
        time.merge!("starts_at" => "2027-01-17T16:00:00Z", "ends_at" => "2027-01-17T18:00:00Z")
        look
        assert_match(/\ASunday, January 17: service starts Sunday, January 17 at 10:00 AM instead of Sunday, January 3 at 10:00 AM;/, told.first.first)
    end

    def test_a_service_that_has_started_is_dropped
        look
        look(now: Time.parse("2027-01-03T16:30:00Z"))
        assert_empty kept
    end

    def test_a_card_that_doesnt_go_out_is_tried_again
        look
        item("You Deserve The Glory")["key_name"] = "Db"
        @board.down = true
        assert look.failed
        @board.down = false
        look
        assert_equal 1, told.size
    end

    def test_a_dry_run_saves_nothing
        look
        item("You Deserve The Glory")["key_name"] = "Db"
        before = File.read(@state)
        look(dry_run: true)
        assert_equal 1, told.size
        assert_equal before, File.read(@state)
    end

    def test_song_changes_the_song_watcher_announces_are_a_card_only
        look
        @announced = { ID => :waiting }
        item("You Deserve The Glory")["key_name"] = "Db"
        look
        assert_equal [false], told.map(&:last)
    end

    def test_what_the_song_watcher_announced
        file = File.join(File.dirname(@state, 2), "songs.json")
        assert_empty PlanWatch.announced(file, NOW)
        File.write(file, JSON.generate("1" => nil, "2" => { "9" => "G" }))
        File.utime(NOW, NOW, file)
        assert_equal({ "1" => :waiting, "2" => { "9" => "G" } }, PlanWatch.announced(file, NOW + 3600))
        assert_equal({ "2" => { "9" => "G" } }, PlanWatch.announced(file, NOW + 4 * 3600))
    end

    def test_night_is_ten_to_seven
        quiet = %w[21:59 22:00 23:30 00:00 06:59 07:00].select { |at| PlanWatch.night?(Time.parse("2026-12-30 #{at}")) }
        assert_equal %w[22:00 23:30 00:00 06:59], quiet
    end

    def test_a_far_off_day_has_its_date_and_two_on_one_day_have_names
        watch = PlanWatch.new(@state, {}, @board, now: NOW)
        wednesday = { plan_id: "1", service_at: "2027-01-07T01:00:00Z", title: "Prayer Gathering", service_type: "Special Events" }
        midweek = { plan_id: "2", service_at: "2027-01-07T01:00:00Z", title: nil, service_type: "Wednesday Service" }
        thursday = wednesday.merge(plan_id: "3", service_at: "2027-01-08T01:00:00Z")
        tuesday = wednesday.merge(plan_id: "4", service_at: "2027-01-06T01:00:00Z")
        evening = wednesday.merge(plan_id: "5", service_at: "2027-01-04T00:00:00Z")
        plans = [wednesday, midweek, thursday, tuesday, evening]
        assert_equal ["Wednesday, January 6, Prayer Gathering", "Wednesday, January 6, Wednesday Service", "Thursday, January 7", "Tuesday", "Sunday night"],
            plans.map { |plan| watch.send(:day, plan, plans) }
    end
end
