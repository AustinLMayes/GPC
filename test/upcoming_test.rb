ENV["TZ"] = "America/Chicago"
gem "minitest", "< 6"
# activesupport needs minitest 5, and minitest 6's installed plugins drop every test from a minitest 5 run
ENV["MT_NO_PLUGINS"] = "1"
require "minitest/autorun"
require "time"
require_relative "../pco/pco"

class UpcomingTest < Minitest::Test
    class FakeApi
        attr_reader :calls

        def initialize(responses, calls = [], path = [])
            @responses, @calls, @path = responses, calls, path
        end

        def method_missing(name, *)
            FakeApi.new(@responses, @calls, @path + [name.to_s])
        end

        def respond_to_missing?(*)
            true
        end

        def [](id)
            FakeApi.new(@responses, @calls, @path + [id.to_s])
        end

        def get(**params)
            @calls << [@path.join("/"), params]
            @responses.fetch(@path.join("/"))
        end
    end

    FROM = Time.parse("2026-12-20T12:00:00Z")
    TO = FROM + 14 * 86_400

    def type(id, name)
        { "id" => id, "attributes" => { "name" => name } }
    end

    def plan(id, sort_date, title, *time_ids, series: nil, length: 3900)
        {
            "id" => id,
            "attributes" => { "sort_date" => sort_date, "title" => title, "series_title" => series, "total_length" => length },
            "relationships" => { "plan_times" => { "data" => time_ids.map { |t| { "type" => "PlanTime", "id" => t } } } }
        }
    end

    def plan_time(id, type, starts_at, ends_at = nil)
        { "type" => "PlanTime", "id" => id, "attributes" => { "time_type" => type, "starts_at" => starts_at, "ends_at" => ends_at } }
    end

    def setup
        @api = FakeApi.new(
            "services/v2/service_types" => { "data" => [type("1", "Sunday AM Service"), type("2", "Midweek Connect"), type("3", "Special Events"), type("4", "Wednesday Service")] },
            "services/v2/service_types/1/plans" => {
                "data" => [
                    plan("10", "2026-12-20T10:00:00Z", "Christmas for Christ Sunday", "a", "b", series: "Behold"),
                    plan("11", "2026-12-27T10:00:00Z", nil, "c", "d"),
                    plan("12", "2027-01-03T10:00:00Z", nil, "e")
                ],
                "included" => [
                    plan_time("a", "rehearsal", "2026-12-20T14:15:00Z"), plan_time("b", "service", "2026-12-20T16:00:00Z", "2026-12-20T18:00:00Z"),
                    plan_time("c", "rehearsal", "2026-12-27T14:15:00Z"), plan_time("d", "service", "2026-12-27T16:00:00Z"),
                    plan_time("e", "service", "2027-01-03T16:00:00Z")
                ]
            },
            "services/v2/service_types/3/plans" => {
                "data" => [plan("30", "2026-12-23T19:00:00Z", "Christmas Candlelight Service", "f", "g"), plan("31", "2026-12-30T19:00:00Z", "Unscheduled")],
                "included" => [plan_time("f", "service", "2026-12-24T01:30:00Z"), plan_time("g", "service", "2026-12-24T01:00:00Z")]
            },
            "services/v2/service_types/4/plans" => { "data" => [] }
        )
        PCO.instance_variable_set(:@pco_api, @api)
    end

    def test_in_scope_plans_in_the_window_soonest_first
        plans = PCO.upcoming(FROM, TO)
        assert_equal [
            { plan_id: "10", service_type_id: "1", service_type: "Sunday AM Service", date: "2026-12-20",
              service_at: "2026-12-20T16:00:00Z", rehearsal_at: "2026-12-20T14:15:00Z",
              ends_at: "2026-12-20T18:00:00Z", title: "Christmas for Christ Sunday", series_title: "Behold" },
            { plan_id: "30", service_type_id: "3", service_type: "Special Events", date: "2026-12-23",
              service_at: "2026-12-24T01:00:00Z", rehearsal_at: nil,
              ends_at: "2026-12-24T02:35:00Z", title: "Christmas Candlelight Service", series_title: nil },
            { plan_id: "11", service_type_id: "1", service_type: "Sunday AM Service", date: "2026-12-27",
              service_at: "2026-12-27T16:00:00Z", rehearsal_at: "2026-12-27T14:15:00Z",
              ends_at: "2026-12-27T17:05:00Z", title: nil, series_title: nil }
        ], plans
    end

    def test_skips_out_of_scope_types_and_asks_for_the_window
        PCO.upcoming(FROM, TO)
        paths = @api.calls.map(&:first)
        refute_includes paths, "services/v2/service_types/2/plans"
        _, params = @api.calls.find { |path, _| path == "services/v2/service_types/1/plans" }
        assert_equal({ filter: "after,before", after: "2026-12-20", before: "2027-01-04" }, params.slice(:filter, :after, :before))
        assert_equal "plan_times", params[:include]
    end

    def test_a_service_that_already_started_is_not_upcoming
        plans = PCO.upcoming(Time.parse("2026-12-20T17:00:00Z"), TO)
        refute_includes plans.map { |p| p[:plan_id] }, "10"
    end

    def test_only_a_rehearsal_before_the_service_that_day_counts
        times = [plan_time("a", "rehearsal", "2026-12-26T14:00:00Z"), plan_time("b", "rehearsal", "2026-12-27T15:00:00Z"),
                 plan_time("c", "rehearsal", "2026-12-27T14:00:00Z"), plan_time("d", "rehearsal", "2026-12-27T20:00:00Z"),
                 plan_time("e", "other", "2026-12-27T12:00:00Z"), plan_time("f", "service", "2026-12-27T16:00:00Z")]
        assert_equal "2026-12-27T14:00:00Z", upcoming_with(times)[:rehearsal_at]
        assert_nil upcoming_with(times.values_at(0, 3, 4, 5))[:rehearsal_at]
    end

    def test_two_services_in_one_day_end_with_the_last
        times = [plan_time("a", "service", "2026-12-27T15:00:00Z", "2026-12-27T16:00:00Z"),
                 plan_time("b", "service", "2026-12-27T17:00:00Z", "2026-12-27T18:30:00Z"),
                 plan_time("c", "service", "2026-12-28T17:00:00Z", "2026-12-28T18:30:00Z")]
        assert_equal %w[2026-12-27T15:00:00Z 2026-12-27T18:30:00Z], upcoming_with(times).values_at(:service_at, :ends_at)
    end

    def upcoming_with(times)
        PCO.instance_variable_set(:@pco_api, FakeApi.new(
            "services/v2/service_types" => { "data" => [type("1", "Sunday AM Service")] },
            "services/v2/service_types/1/plans" => { "data" => [plan("10", "2026-12-27T10:00:00Z", nil, *times.map { |t| t["id"] })], "included" => times }
        ))
        PCO.upcoming(FROM, TO).first
    end

    def test_missing_credentials_name_the_variable_and_where_it_lives
        PCO.instance_variable_set(:@pco_api, nil)
        saved = ENV.to_h.slice("PCO_API_KEY", "PCO_API_SECRET")
        ENV.delete("PCO_API_KEY")
        ENV["PCO_API_SECRET"] = "x"
        error = assert_raises(RuntimeError) { PCO.upcoming(FROM, TO) }
        assert_includes error.message, "PCO_API_KEY isn't set"
        assert_includes error.message, "Launch vault"
    ensure
        ENV.update(saved)
        PCO.instance_variable_set(:@pco_api, nil)
    end
end
