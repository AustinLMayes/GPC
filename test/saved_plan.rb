require "json"
require_relative "fake_api"
require_relative "../pco/pco"

module SavedPlan
    FILE = File.join(__dir__, "fixtures", "plan-watch-2027-01-03.json")
    TYPE = "393078"
    ID = "94121476"
    PLAN = "services/v2/service_types/#{TYPE}/plans/#{ID}"
    PARTS = %w[items plan_times notes team_members]

    def saved = JSON.parse(File.read(FILE))

    def replies(saved)
        PARTS.to_h { |part| ["#{PLAN}/#{part}", saved[part]] }.merge(PLAN => saved["plan"])
    end

    def answer_with(replies)
        FakeApi.new(replies).tap { |api| PCO.instance_variable_set(:@pco_api, api) }
    end

    def copy_of(saved)
        answer_with(replies(saved))
        PCO.plan_copy(TYPE, ID)
    end

    def teardown
        PCO.instance_variable_set(:@pco_api, nil)
    end
end
