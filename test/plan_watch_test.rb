ENV["TZ"] = "America/Chicago"
gem "minitest", "< 6"
ENV["MT_NO_PLUGINS"] = "1"
require "minitest/autorun"
require "minitest/mock"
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

    def test_a_change_to_another_team_leaves_the_card_alone
        look
        item("You Deserve The Glory")["key_name"] = "Db"
        look
        @board.up = true
        said = kept.first[:said]
        cashier = @plan["team_members"]["data"].find { |p| p["attributes"]["team_position_name"] == "Cashier" }["attributes"]
        cashier["status"] = cashier["status"] == "C" ? "D" : "C"
        look
        assert_includes @out, "Sunday: no change"
        assert_equal 1, told.size
        assert_equal said, kept.first[:said]
        assert_equal cashier["status"], kept.first[:copy][:people].find { |p| p[:position] == "Cashier" }[:status]
    end

    def test_a_renamed_team_is_named_in_the_output
        look
        refute_includes @out, "unknown team"
        @plan["team_members"]["included"].find { |t| t["attributes"]["name"] == "Band" }["attributes"]["name"] = "Worship Band"
        look
        assert_includes @out, "Sunday: unknown team Worship Band, so its people are left out"
        assert_empty told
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
        assert_equal({ "2" => { "9" => "G" } }, PlanWatch.announced(file, NOW + 13 * 3600))
    end

    def test_a_change_overnight_waits_for_seven
        look
        item("You Deserve The Glory")["key_name"] = "Db"
        good = File.read(@state)
        %w[2026-12-30T22:00 2026-12-30T23:30 2026-12-31T00:00 2026-12-31T06:59].each { |at| look(now: Time.parse(at)) }
        assert_empty told
        assert_equal good, File.read(@state)
        look(now: Time.parse("2026-12-31T07:00"))
        assert_equal 1, told.size
    end

    def test_the_song_watchers_announcement_covers_only_the_first_look_after_it
        look
        item("You Deserve The Glory")["key_name"] = "Db"
        sung = SongWatch.announced(PCO.plan_copy(TYPE, ID)[:items])
        @announced = { ID => JSON.parse(JSON.generate(sung)) }
        look
        item("You Deserve The Glory")["key_name"] = "E"
        look
        item("You Deserve The Glory")["key_name"] = "Db"
        look
        item("You Deserve The Glory")["title"] = "Gratitude"
        look
        assert_equal [false, true, true, true], told.map(&:last)
    end

    def test_a_look_with_no_items_doesnt_use_up_the_announcement
        look
        item("You Deserve The Glory")["key_name"] = "Db"
        @announced = { ID => SongWatch.announced(PCO.plan_copy(TYPE, ID)[:items]) }
        @plan["plan"]["data"]["attributes"]["items_count"] = 0
        look(changed: { "#{PLAN}/items" => empty })
        look
        assert_equal [false], told.map(&:last)
    end

    def test_one_missing_part_is_a_failed_read_even_when_the_plan_isnt_listed
        look
        good = File.read(@state)
        gone = ->(_) { raise PCO::API::Errors::NotFound.allocate }
        [true, false].each do |listed|
            @listed = listed
            assert look(changed: { "#{PLAN}/team_members" => gone }).failed
        end
        @listed = true
        assert look(changed: { PLAN => gone }).failed
        @listed = false
        assert look(changed: { PLAN => ->(_) { raise Faraday::TimeoutError } }).failed
        assert_empty told
        assert_equal good, File.read(@state)
    end

    def test_waiting_for_songs_doesnt_use_up_the_announcement
        @announced = { ID => :waiting }
        2.times { look }
        item("You Deserve The Glory")["key_name"] = "Db"
        @announced = { ID => SongWatch.announced(PCO.plan_copy(TYPE, ID)[:items]) }
        look
        assert_equal [false], told.map(&:last)
    end

    def test_a_deleted_plans_card_that_doesnt_go_out_is_tried_again
        look
        @listed = false
        gone = ->(_) { raise PCO::API::Errors::NotFound.allocate }
        @board.down = true
        assert look(changed: { PLAN => gone }).failed
        assert_equal 1, kept.size
        @board.down = false
        look(changed: { PLAN => gone })
        assert_equal 1, told.size
    end

    def test_a_page_that_stops_short_is_a_failed_read
        look
        first = ->(params) { @plan["items"].merge("data" => params[:offset].zero? ? items.first(20) : []) }
        assert look(changed: { "#{PLAN}/items" => first }).failed
        assert_empty told
    end

    def test_people_and_notes_the_plan_counts_but_doesnt_send_are_a_failed_read
        @plan["notes"] = { "data" => [@plan["a_plan_note"]], "meta" => { "total_count" => 1 } }
        @plan["plan"]["data"]["attributes"]["plan_notes_count"] = 1
        look
        assert look(changed: { "#{PLAN}/notes" => empty }).failed
        assert look(changed: { "#{PLAN}/team_members" => empty }).failed
        assert_empty told
    end

    def test_what_is_only_for_the_card_stays_out_of_a_pushed_headline
        look
        item("You Deserve The Glory")["key_name"] = "Db"
        item("Welcome")["description"] = "Greet the <new> kids"
        look
        assert_equal [["Sunday: You Deserve The Glory key set to D flat; 1 more change", true]], told
        assert_includes @board.told.first[2], "- Welcome note: Greet the new kids"
    end

    def with_ax(out, code)
        calls = []
        answer = lambda do |*argv, **options|
            calls << [argv, options]
            [out, Struct.new(:success?).new(code.zero?)]
        end
        Open3.stub(:capture2e, answer) { capture_io { yield PlanBoard.new } }
        calls
    end

    def test_the_board_replaces_its_card_and_is_quiet_only_when_nothing_pushes
        argv = %w[ax tell --kind notify --board --thread plan/1 --replace]
        [[true, []], [false, ["--quiet"]]].each do |push, quiet|
            calls = with_ax("warning: already initialized constant X\nnotify: on the Now board\n", 0) { |board| board.tell("plan/1", "Sunday: x", "- x", push) }
            assert_equal [[[*argv, *quiet, "--what", "Sunday: x", "--body-file", "-"], { stdin_data: "- x" }]], calls
        end
    end

    def test_a_card_ax_didnt_put_up_raises
        [["ax tell: the store is busy", 1], ["notify: already on the Now board since 2026-12-30, so nothing was added", 0]].each do |out, code|
            assert_raises(RuntimeError) { with_ax(out, code) { |board| board.tell("plan/1", "x", "x", true) } }
        end
    end

    def test_whether_a_card_is_still_up
        { "queued:   (2026-12-30)" => [0, true], "already shipped:   via done (2026-12-30)" => [0, false], "not queued" => [1, false] }.each do |out, (code, up)|
            with_ax(out, code) { |board| assert_equal up, board.up?("plan/1") }
        end
        assert_raises(RuntimeError) { with_ax("ax queue has: the store is busy", 1) { |board| board.up?("plan/1") } }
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
