gem "minitest", "< 6"
ENV["MT_NO_PLUGINS"] = "1"
require "minitest/autorun"
require "open3"
require "rbconfig"
require "socket"
require "timeout"

class WatchListenersTest < Minitest::Test
    parallelize_me!

    WATCH = File.expand_path("../watch", __dir__)
    CAPTURE = File.readlines("#{__dir__}/fixtures/atem-1me4k-v8.2.txt", chomp: true).map { |line| [line].pack("H*") }
    # CG 2 runs the listeners on the Ruby that comes with macOS
    RUBY = File.exist?("/usr/bin/ruby") ? "/usr/bin/ruby" : RbConfig.ruby

    def device
        UDPSocket.new.tap { |socket| socket.bind("127.0.0.1", 0) }
    end

    def listen(script, socket, *args)
        Open3.popen2e(RUBY, "-", "127.0.0.1", socket.local_address.ip_port.to_s, *args) do |stdin, out, process|
            stdin.write(File.read("#{WATCH}/#{script}.rb"))
            stdin.close
            yield out
        ensure
            Process.kill("KILL", process.pid) if process.alive?
        end
    end

    def until_line(out, wanted, seen = [])
        Timeout.timeout(20) do
            seen << out.gets(chomp: true) until seen.last.to_s.match?(wanted) || out.eof?
        end
        seen.reject(&:empty?).map { |line| line.sub(/\A\d\d:\d\d:\d\d /, "") }
    end

    def command(name, data)
        [data.bytesize + 8, 0, name].pack("n2a4") + data
    end

    def meters(program, wing)
        level = ->(db) { [(8_388_607 * 10**(db / 20.0)).round] * 4 }
        [2, 0].pack("n2") + (level[program] + level[-120]).pack("N8") + [8, 1001].pack("n2") + (level[-120] + level[wing]).pack("N8")
    end

    def packet(id, payload, flags = 1)
        [flags << 11 | payload.bytesize + 12, 0x8001, 0, 0, 0, id].pack("n6") + payload
    end

    def atem(socket, asked)
        Thread.new do
            sent = CAPTURE.dup
            id = 0
            loop do
                data, from = socket.recvfrom(2048)
                reply = ->(bytes) { socket.send(bytes, 0, from[3], from[1]) }
                flags, acked = data.unpack("Cx3n").then { |head, ack| [head >> 3, ack] }
                next reply.(packet(0, [2, 0].pack("N2"), 2)) if flags == 2
                if flags == 1
                    asked << data[12..]
                    id += 1
                    next reply.(packet(id, command("AMLv", meters(-18, -20))))
                end
                asked << :other if flags != 16
                next if acked < id
                reply.(packet(id + 2, command("PrgI", [0, 0, 9].pack("CCn")))) if id == 3
                next if sent.empty?
                id += 1
                reply.(packet(id, sent.shift))
            end
        end
    end

    def test_the_atem_listener_reads_a_real_1me_4k_and_asks_only_for_meters
        socket = device
        asked = []
        server = atem(socket, asked)
        lines = listen("atem", socket, "1001") { |out| until_line(out, /audio/) }
        assert_equal ["me1 pgm 5 3. URSA", "me1 pvw 3 1. PTZ 1", "dsk1 off", "dsk2 off", "aux1 3 1. PTZ 1", "aux2 4 2. PTZ 2", "aux3 5 3. URSA", "macro idle",
                      "audio program -18.0 wing -20.0"], lines
        assert_equal [["000c000053414c4e01000000"].pack("H*")], asked.uniq
    ensure
        server&.kill
    end

    def test_the_atem_listener_follows_cuts_and_macros
        socket = device
        moves = command("MPrp", [8, 1, 0, 14, 0].pack("nCCnn") + "CG 1 TO SIDES\0") + command("MRPr", [1, 0, 8].pack("CCn")) +
                command("InPr", [8].pack("n") + "CG1".ljust(34, "\0")) + command("AuxS", [2, 0, 8].pack("CCn")) +
                command("MRPr", [0, 0, 0xffff].pack("CCn")) + command("DskS", [0, 1, 0, 0, 0, 0, 0, 0].pack("C8"))
        server = Thread.new do
            _, from = socket.recvfrom(2048)
            [packet(0, [2, 0].pack("N2"), 2), packet(1, moves)].each { |bytes| socket.send(bytes, 0, from[3], from[1]) }
        end
        lines = listen("atem", socket, "1001") { |out| until_line(out, /dsk1/) }
        assert_equal ["macro run 9 CG 1 TO SIDES", "aux3 8 CG1", "macro idle", "dsk1 on"], lines
        server.join
    end

    def osc(*parts)
        parts.map { |part| part.is_a?(String) ? part + "\0" * (4 - part.bytesize % 4) : [part].pack(part.is_a?(Float) ? "g" : "l>") }.join
    end

    def test_the_wing_listener_reads_names_mutes_and_faders_and_only_sends_gets
        socket = device
        names = { "/ch/33" => "LAV 1", "/dca/7" => "BAND", "/mgrp/1" => "BAND" }
        asked = []
        muted = 0
        server = Thread.new do
            loop do
                data, from = socket.recvfrom(2048)
                asked << data
                path = data.unpack1("Z*")
                next if path == "/ch/33/name" && asked.count(data) == 1
                strip, what = path.match(%r{(.+)/(\w+)}).captures
                muted += 1 if path == "/ch/33/mute"
                answer = case what
                         when "name" then [",s", names.fetch(strip, "")]
                         when "mute" then [",sfi", "0", 0.0, path == "/ch/33/mute" && muted < 3 ? 1 : 0]
                         when "fdr" then [",sff", "-5.8", 0.6, -5.8]
                         end
                socket.send(osc(path, *answer), 0, from[3], from[1])
            end
        end
        lines = listen("wing", socket) { |out| until_line(out, /LAV 1 mute off/) }
        assert_equal ["ch 33 LAV 1 fader -5.8", "ch 33 LAV 1 mute off", "ch 33 LAV 1 mute on", "dca 7 BAND fader -5.8", "dca 7 BAND mute off", "mgrp 1 BAND mute off"], lines.sort
        assert(asked.all? { |data| data == osc(data.unpack1("Z*")) && data.match?(%r{\A/(ch|dca|mgrp)/\d+/(name|mute|fdr)\0}) })
    ensure
        server&.kill
    end

    def test_a_listener_says_nothing_and_ends_when_the_device_is_off
        %w[atem wing].map do |script|
            Thread.new { listen(script, device, "1001") { |out| assert_empty Timeout.timeout(15) { out.read } } }
        end.each(&:join)
    end
end
