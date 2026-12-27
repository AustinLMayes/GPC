require "shellwords"
require "time"

module WatchSchedule
    BEFORE_SERVICE = 90 * 60
    AFTER_SERVICE = 60 * 60
    SLUG = /\Aservice-watch-\d+\z/

    module_function

    def slug(plan) = "service-watch-#{plan[:plan_id]}"

    def changes(plans, tasks, from, to)
        ran, waiting = tasks.select { |t| SLUG.match?(t["slug"]) }.partition { |t| t["paused"] }
        wanted = plans.map { |p| watch(p) }.reject { |w| ran.any? { |t| t["slug"] == w[:slug] } }
        wanted, scheduled = wanted.partition { |w| waiting.none? { |t| same?(t, w) } }
        waiting = waiting.reject { |t| scheduled.any? { |w| w[:slug] == t["slug"] } }
        stale = waiting.select { |t| wanted.any? { |w| w[:slug] == t["slug"] } || starts_at(t).between?(from, to) }
        stale.map { |t| removal(t) } + wanted
    end

    def watch(plan)
        service_at = Time.parse(plan[:service_at]).localtime
        start = plan[:rehearsal_at] ? Time.parse(plan[:rehearsal_at]).localtime : service_at - BEFORE_SERVICE
        stop = Time.parse(plan[:ends_at]).localtime + AFTER_SERVICE
        command = ["./service-watch", "--plan", plan[:plan_id], "--at", stamp(service_at), "--until", stamp(stop)]
        at, on = start.strftime("%H:%M"), start.strftime("%Y-%m-%d")
        argv = ["ax", "job", "add", "--slug", slug(plan), "--title", "Service watch: #{plan[:service_type]} #{plan[:date]}",
                "--repo", "GPC", "--runner", "command", "--command", command.shelljoin, "--at", at, "--on", on,
                "--window", "any", "--once"]
        { action: "add", plan_id: plan[:plan_id], slug: slug(plan), at: at, on: on, until: stamp(stop), command: command, argv: argv }
    end

    def removal(task)
        { action: "remove", slug: task["slug"], at: task["at"], on: task["on"], argv: ["ax", "job", "remove", task["slug"]] }
    end

    def same?(task, watch)
        task.values_at("slug", "at", "on", "command") == watch.values_at(:slug, :at, :on, :command)
    end

    def starts_at(task) = Time.parse("#{task["on"]} #{task["at"]}")

    def stamp(time) = time.strftime("%Y-%m-%dT%H:%M")
end
