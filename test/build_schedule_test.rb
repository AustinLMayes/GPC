ENV["TZ"] = "America/Chicago"
gem "minitest", "< 6"
ENV["MT_NO_PLUGINS"] = "1"
require "minitest/autorun"
require "time"
require_relative "../pco/build_schedule"

class BuildScheduleTest < Minitest::Test
    SUNDAY = { plan_id: "11", service_type_id: "1", service_type: "Sunday AM Service", date: "2026-12-27",
               service_at: "2026-12-27T16:00:00Z", title: nil, series_title: nil }
    CANDLELIGHT = { plan_id: "30", service_type_id: "3", service_type: "Special Events", date: "2026-12-23",
                    service_at: "2026-12-24T01:00:00Z", title: "Christmas Candlelight Service", series_title: nil }

    def tasks(*slugs)
        slugs.map { |s| { "slug" => s, "once" => true, "paused" => true } }
    end

    def test_one_build_per_unscheduled_service_five_hours_before_it_in_local_time
        builds = BuildSchedule.missing([SUNDAY, CANDLELIGHT], tasks("something-else"))
        assert_equal [["cg2-build-11", "05:00", "2026-12-27"], ["cg2-build-30", "14:00", "2026-12-23"]],
                     builds.map { |b| [b[:slug], b[:at], b[:on]] }
    end

    def test_a_service_with_a_build_task_is_left_alone_even_after_it_ran
        assert_equal ["cg2-build-30"], BuildSchedule.missing([SUNDAY, CANDLELIGHT], tasks("cg2-build-11")).map { |b| b[:slug] }
    end

    def test_the_add_is_a_one_time_task_in_gpc_at_any_hour
        argv = BuildSchedule.missing([SUNDAY], []).first[:argv]
        assert_equal %w[ax job add --slug cg2-build-11], argv.first(5)
        flags = (argv.drop(3) - ["--once"]).each_slice(2).to_h
        assert_equal "05:00", flags["--at"]
        assert_equal "2026-12-27", flags["--on"]
        assert_equal "GPC", flags["--repo"]
        assert_equal "any", flags["--window"]
        assert_equal "-", flags["--body-file"]
        assert_includes argv, "--once"
    end

    def test_the_prompt_names_the_plan_and_the_service
        build = BuildSchedule.missing([CANDLELIGHT], []).first
        assert_includes build[:prompt], "PCO plan 30"
        assert_includes build[:prompt], "Special Events 2026-12-23 (Christmas Candlelight Service)"
        assert_includes build[:prompt], "19:00"
        assert_includes build[:prompt], BuildSchedule::PLAN
        assert_equal "CG 2 build: Special Events 2026-12-23", build[:argv][build[:argv].index("--title") + 1]
    end

    def test_apply_runs_each_with_its_prompt_on_stdin_and_carries_on_past_a_refusal
        seen = []
        run = lambda do |argv, prompt|
            seen << [argv[4], prompt]
            argv[4] == "cg2-build-11" ? [false, "already scheduled"] : [true, "added"]
        end
        builds = BuildSchedule.missing([SUNDAY, CANDLELIGHT], [])
        results = BuildSchedule.apply(builds, run)
        assert_equal builds.map { |b| [b[:slug], b[:prompt]] }, seen
        assert_equal [[false, "already scheduled"], [true, "added"]], results.map { |r| [r[:ok], r[:output]] }
    end
end
