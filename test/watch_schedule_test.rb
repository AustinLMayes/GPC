ENV["TZ"] = "America/Chicago"
gem "minitest", "< 6"
ENV["MT_NO_PLUGINS"] = "1"
require "minitest/autorun"
require_relative "../pco/watch_schedule"

class WatchScheduleTest < Minitest::Test
    SUNDAY = { plan_id: "11", service_type: "Sunday AM Service", date: "2027-01-03", service_at: "2027-01-03T16:00:00Z",
               rehearsal_at: "2027-01-03T14:15:00Z", ends_at: "2027-01-03T18:00:00Z" }
    WATCH_NIGHT = { plan_id: "30", service_type: "Special Events", date: "2026-12-31", service_at: "2027-01-01T04:00:00Z",
                    rehearsal_at: nil, ends_at: "2027-01-01T06:15:00Z" }
    FROM = Time.parse("2026-12-28 09:00")
    TO = FROM + 14 * 86_400

    def changes(plans, tasks = [], from = FROM)
        WatchSchedule.changes(plans, tasks, from, TO)
    end

    def task(plan, **over)
        watch = WatchSchedule.watch(plan)
        watch.slice(:slug, :at, :on, :command).merge(paused: false, **over).transform_keys(&:to_s)
    end

    def moves(jobs)
        jobs.map { |j| [j[:action], j[:slug], j[:at], j[:on]] }
    end

    def test_runs_from_rehearsal_or_ninety_minutes_before_to_an_hour_after_the_end
        assert_equal [["08:15", "2027-01-03", "2027-01-03T13:00"], ["20:30", "2026-12-31", "2027-01-01T01:15"]],
                     changes([SUNDAY, WATCH_NIGHT]).map { |w| w.values_at(:at, :on, :until) }
    end

    def test_the_add_is_a_one_time_command_naming_the_plan_and_its_times
        argv = changes([SUNDAY]).first[:argv]
        assert_equal %w[ax job add --slug service-watch-11], argv.first(5)
        assert_includes argv, "--once"
        flags = (argv.drop(3) - ["--once"]).each_slice(2).to_h
        assert_equal ["GPC", "command", "any"], flags.values_at("--repo", "--runner", "--window")
        assert_equal "./service-watch --plan 11 --at 2027-01-03T10:00 --until 2027-01-03T13:00", flags["--command"]
    end

    def test_a_scheduled_or_already_run_service_is_left_alone
        assert_empty changes([SUNDAY], [task(SUNDAY)])
        assert_empty changes([SUNDAY], [task(SUNDAY, paused: true, at: "07:00")])
    end

    def test_a_moved_start_or_end_replaces_the_run
        moved = SUNDAY.merge(rehearsal_at: "2027-01-03T13:30:00Z")
        assert_equal [["remove", "service-watch-11", "08:15", "2027-01-03"], ["add", "service-watch-11", "07:30", "2027-01-03"]],
                     moves(changes([moved], [task(SUNDAY)]))
        assert_equal %w[remove add], changes([SUNDAY.merge(ends_at: "2027-01-03T18:30:00Z")], [task(SUNDAY)]).map { |j| j[:action] }
    end

    def test_a_plan_gone_from_the_window_loses_its_run_and_nothing_else_does
        later = task(SUNDAY, slug: "service-watch-12", on: "2027-02-07")
        started = task(SUNDAY, slug: "service-watch-13", on: "2026-12-28", at: "08:15")
        other = { "slug" => "service-watcher-with-live-alerts-gpc-0ebb", "paused" => false }
        assert_equal [["remove", "service-watch-11", "08:15", "2027-01-03"]], moves(changes([], [task(SUNDAY), later, started, other]))
    end
end
