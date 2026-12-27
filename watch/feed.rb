require "open3"

class Feed
    QUIET = 15
    RETRY = 5

    def initialize(source, argv, script, &sink)
        @source = source
        @argv = argv
        @script = script
        @sink = sink
    end

    def run
        loop do
            stream
            say("lost") unless @lost
            @lost = true
            sleep RETRY
        end
    end

    private

    def stream
        Open3.popen2e(*@argv) do |stdin, out, process|
            stdin.write(@script)
            stdin.close
            read(out)
        ensure
            stop(process)
        end
    rescue SystemCallError, IOError => e
        say("failed: #{e.message}")
    end

    def read(out)
        connected = false
        while out.wait_readable(QUIET) && (line = out.gets)
            line = line.scrub.chomp
            if line.empty? && !connected
                connected = true
                @lost = false
                say("connected")
            end
            @sink.call(@source, line) unless line.empty?
        end
    end

    def stop(process)
        Process.kill("TERM", process.pid)
    rescue Errno::ESRCH
        nil
    end

    def say(text)
        @sink.call(@source, "#{Time.now.strftime("%H:%M:%S")} #{text}")
    end
end
