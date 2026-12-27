require "open3"
require_relative "edit"

# How we reach Onyx at GPC. What to say to it is in the onyx gem
module LightingPC
    extend self

    HOST = "gpc-lighting"
    JUMP = "gpc-cg2"
    MANAGER = "192.168.7.84:2323"
    READ_STDIN = "$ErrorActionPreference='Stop'; Invoke-Expression ([Console]::In.ReadToEnd())"
    FAILED = "FAILED "
    ON_DESKTOP = <<~PS
        $out = try { & {
        %s
        } | Out-String -Width 500 } catch { "#{FAILED}$_" }
        [IO.File]::WriteAllText("$PSScriptRoot\\out.tmp", $out)
        Move-Item "$PSScriptRoot\\out.tmp" "$PSScriptRoot\\out.txt"
    PS

    def onyx
        Onyx::Live.new(self)
    end

    def read
        Show.new(onyx.show.data)
    end

    def manager
        IO.popen(["ssh", "-T", "-o", "ConnectTimeout=10", "-W", MANAGER, JUMP], "r+", err: File::NULL) do |io|
            io.timeout = 15
            yield Onyx::Live::Manager.new(io)
        ensure
            Process.kill("TERM", io.pid)
        end
    end

    def desktop
        Onyx::Live::Desktop.new(page: Show::PAGE, cue: Show::SEGMENT_CONFIG, last: Show::LAST_X)
    end

    def install_desktop(dir)
        desktop.save(dir)
        out, status = Open3.capture2e("scp", "-q", "-r", "-o", "ConnectTimeout=10", *desktop.files.keys.map { |name| File.join(dir, name[%r{\A[^/]+}]) }.uniq, "#{HOST}:Desktop/")
        raise "Couldn't copy to #{HOST}: #{errors(out)}" unless status.success?
        run_on_desktop(desktop.shortcuts)
    end

    # Runs the launcher that's on the desktop and answers its question with N
    def try_desktop
        run("'n' | cmd /c \"$HOME\\Desktop\\#{desktop.files.keys.first}\"")
    end

    # Runs in the session someone is logged in to, without a window. SSH gets a session of its own that Explorer doesn't listen to
    def run_on_desktop(script)
        out = run(<<~PS)
            $dir = Join-Path $env:LOCALAPPDATA "Temp\\gpc-$(New-Guid)"
            [void](New-Item -ItemType Directory $dir)
            $script = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('#{[ON_DESKTOP % script].pack("m0")}'))
            [IO.File]::WriteAllText("$dir\\run.ps1", $script)
            $action = New-ScheduledTaskAction -Execute conhost.exe -Argument "--headless powershell -NoProfile -ExecutionPolicy Bypass -File `"$dir\\run.ps1`""
            $user = New-ScheduledTaskPrincipal -UserId (whoami) -LogonType Interactive -RunLevel Limited
            $task = Split-Path $dir -Leaf
            try {
              [void](Register-ScheduledTask -TaskName $task -Action $action -Principal $user)
              Start-ScheduledTask $task
              for ($try = 0; $try -lt 60 -and !(Test-Path "$dir\\out.txt"); $try++) { Start-Sleep -Milliseconds 500 }
              if (!(Test-Path "$dir\\out.txt")) { throw 'Nothing ran on the desktop, is anyone logged in?' }
              [IO.File]::ReadAllText("$dir\\out.txt")
            } finally {
              Unregister-ScheduledTask $task -Confirm:$false
              Remove-Item $dir -Recurse -Force
            }
        PS
        raise "On the desktop of #{HOST}: #{out.strip.delete_prefix(FAILED)}" if out.start_with?(FAILED)
        out
    end

    def command
        "powershell -NoProfile -EncodedCommand #{[READ_STDIN.encode("UTF-16LE")].pack("m0")}"
    end

    def run(script, &block)
        return stream(script, &block) if block
        out, err, status = Open3.capture3(*ssh, stdin_data: script)
        raise "PowerShell on #{HOST} failed: #{errors(err)}" unless status.success?
        out
    end

    private

    def stream(script)
        Open3.popen3(*ssh("-o", "ServerAliveInterval=15")) do |stdin, out, err, process|
            stdin.write(script)
            stdin.close
            errs = Thread.new { err.read }.tap { |thread| thread.report_on_exception = false }
            out.each_line(chomp: true) { |line| yield line.scrub }
            raise "Lost #{HOST}: #{errors(errs.value)}" unless process.value.success?
        ensure
            Process.kill("TERM", process.pid) if process.alive?
        end
    end

    def ssh(*options)
        ["ssh", "-T", "-o", "ConnectTimeout=10", *options, HOST, command]
    end

    def errors(text)
        text.lines.grep_v(/\A\*\* /).join
    end
end
