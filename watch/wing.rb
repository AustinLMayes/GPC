require "socket"

# The desk has one subscription and the last client to ask takes it, so this only sends gets
class WingListener
    STRIPS = { "ch" => 40, "dca" => 16, "mgrp" => 8 }
    GONE = 5
    BATCH = 5
    PAUSE = 0.25

    def initialize(host, port)
        @socket = UDPSocket.new
        @socket.connect(host, port)
        @names = {}
        @last = {}
        @queue = []
        @heard = @beat = @asked = now
    end

    def run
        while now - @heard < GONE
            receive if IO.select([@socket], nil, nil, 0.05)
            next if now - @asked < PAUSE
            @asked = now
            ask
            beat
        end
    rescue SystemCallError
        nil
    end

    private

    def now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    def beat
        return if @names.empty? || now - @beat < 1
        @beat = now
        puts
    end

    def ask
        @queue = unnamed.empty? ? values : unnamed if @queue.empty?
        @queue.shift(BATCH).each { |path| @socket.send(padded(path), 0) }
    end

    def unnamed
        STRIPS.flat_map { |kind, count| (1..count).map { |i| "/#{kind}/#{i}/name" } }.reject { |path| @names.key?(path[1..-6]) }
    end

    def values
        @names.reject { |_, name| name.empty? }.keys.flat_map do |strip|
            strip.start_with?("mgrp") ? ["/#{strip}/mute"] : ["/#{strip}/mute", "/#{strip}/fdr"]
        end
    end

    def padded(text)
        text + "\0" * (4 - text.bytesize % 4)
    end

    def receive
        path, *args = message(@socket.recv(2048))
        strip, what = path.to_s[1..-1].to_s.scan(%r{\A(\w+/\d+)/(name|mute|fdr)\z}).first
        return if strip.nil? || args.empty?
        @heard = now
        case what
        when "name" then @names[strip] = args.first.to_s.strip
        when "mute" then say(strip, "mute", args.last.to_i == 1 ? "on" : "off")
        when "fdr" then say(strip, "fader", args.last.to_f.round(1))
        end
    end

    def message(data)
        path, data = string(data)
        types, data = string(data)
        args = types.to_s.delete(",").chars.map do |type|
            next (value, data = string(data)).first if type == "s"
            value, data = data.unpack(type == "f" ? "g" : "l>").first, data.byteslice(4..-1)
            value
        end
        [path, *args]
    end

    def string(data)
        text = data.to_s.unpack("Z*").first
        [text.dup.force_encoding("UTF-8").scrub, data.to_s.byteslice(padded(text).bytesize..-1).to_s]
    end

    def say(strip, what, value)
        return if @last[[strip, what]] == value
        @last[[strip, what]] = value
        puts "#{Time.now.strftime("%H:%M:%S")} #{strip.tr("/", " ")} #{@names[strip]} #{what} #{value}"
    end
end

$stdout.sync = true
WingListener.new(ARGV[0], ARGV[1].to_i).run
