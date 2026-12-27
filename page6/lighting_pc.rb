require "json"
require "open3"
require_relative "edit"

module LightingPC
    extend self

    HOST = "gpc-lighting"
    EDIT_SCRIPT = File.expand_path("~/Projects/agent-skills/skills/church-onyx-lighting/edit-live-page.ps1")
    READ_STDIN = "$ErrorActionPreference='Stop'; Invoke-Expression ([Console]::In.ReadToEnd())"

    def read
        Show.new(JSON.parse(run(File.read(File.join(__dir__, "read-show.ps1")))))
    end

    def apply(edit)
        edit.stages.each do |lines, check|
            run(edit_script(lines))
            read_back(&check)
        end
        read_back { |live| edit.verify(live) }
    end

    def edit_script(lines)
        [File.read(EDIT_SCRIPT), *lines, ""].join("\n")
    end

    def command
        "powershell -NoProfile -EncodedCommand #{[READ_STDIN.encode("UTF-16LE")].pack("m0")}"
    end

    private

    def read_back(tries = 5)
        yield read
    rescue Edit::Mismatch
        raise if (tries -= 1).zero?
        sleep 1
        retry
    end

    def run(script)
        out, err, status = Open3.capture3("ssh", "-o", "ConnectTimeout=10", HOST, command, stdin_data: script)
        raise "PowerShell on #{HOST} failed: #{err.lines.grep_v(/\A\*\* /).join}" unless status.success?
        out
    end
end
