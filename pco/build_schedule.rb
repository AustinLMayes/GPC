require "open3"
require "time"

module BuildSchedule
    PLAN = "01a29208-af4b-711c-b65d-f5739d72b881"
    LEAD = 5 * 3600

    PROMPT = <<~PROMPT
        Build CG 2 for PCO plan %{plan_id}: %{service}, service at %{service_at} local.

        Plan church-service-build (`ax brief %{plan}`) has the steps and the rules, DECISIONS.md beside it the calls.
        Fetch the week's Dropbox folder through the connector (read-only), run church-week-media, church-sermon-notes
        and church-plan-slots into a build spec, check it with `bin/outline`, then write it inside `bin/propres cycle`
        (`bin/theme set`, `bin/presentation write`, `bin/playlist write`) and finish with `bin/theme prune`.
        Name the playlist after the date with church-plan-slots' `check.rb name --plan plan.json --day upcoming.json`
        (`pco/upcoming.rb --days 3` saved beside the build), never after the plan's title.
        No Dropbox content means songs only. ProPresenter open means an `ax ask` to close it. Anything else you can't
        handle is an `ax ask` whose answer reruns the build and goes into the skill it belongs to.
    PROMPT

    module_function

    def slug(plan) = "cg2-build-#{plan[:plan_id]}"

    def missing(plans, tasks)
        scheduled = tasks.map { |t| t["slug"] }
        plans.reject { |p| scheduled.include?(slug(p)) }.map { |p| build(p) }
    end

    def build(plan)
        service_at = Time.parse(plan[:service_at]).localtime
        start = service_at - LEAD
        service = "#{plan[:service_type]} #{plan[:date]}"
        prompt = format(PROMPT, plan_id: plan[:plan_id], plan: PLAN, service_at: service_at.strftime("%H:%M"),
                                service: plan[:title] ? "#{service} (#{plan[:title]})" : service)
        at, on = start.strftime("%H:%M"), start.strftime("%Y-%m-%d")
        argv = ["ax", "job", "add", "--slug", slug(plan), "--title", "CG 2 build: #{service}", "--repo", "GPC",
                "--at", at, "--on", on, "--window", "any", "--once", "--body-file", "-"]
        { action: "add", plan_id: plan[:plan_id], slug: slug(plan), at: at, on: on, argv: argv, prompt: prompt }
    end

    def apply(jobs, run = method(:ax))
        jobs.map do |job|
            ok, output = run.call(job[:argv], job[:prompt])
            job.except(:argv, :prompt).merge(ok: ok, output: output)
        end
    end

    def ax(argv, prompt)
        out, status = Open3.capture2e(*argv, stdin_data: prompt.to_s)
        [status.success?, out.lines.reject { |l| l.start_with?("Ignoring ") }.join.strip]
    end
end
