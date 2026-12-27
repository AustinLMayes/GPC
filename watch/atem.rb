require "socket"

class AtemListener
    HELLO = ["101453ab00000000003a00000100000000000000"].pack("H*")
    WANTS_ACK, NEW_SESSION, ACK = 1, 2, 16
    GONE = 5
    WINDOW = 5
    FULL_SCALE = 8388607.0

    def initialize(host, port, wing_input)
        @socket = UDPSocket.new
        @socket.connect(host, port)
        @wing_input = wing_input
        @acked = 0
        @inputs = {}
        @macros = {}
        @last = {}
        @loudest = {}
        @heard = @second = @window = now
    end

    def run
        @socket.send(HELLO, 0)
        while now - @heard < GONE
            receive if IO.select([@socket], nil, nil, 0.25)
            next if now - @second < 1
            @second = now
            every_second
        end
    rescue SystemCallError
        nil
    end

    private

    def now
        Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end

    def every_second
        return @socket.send(HELLO, 0) if @session.nil?
        puts
        return @window = now unless @ready
        ask_for_levels if @loudest.empty?
        report_audio if now - @window >= WINDOW
    end

    def receive
        packet = @socket.recv(2048)
        return if packet.bytesize < 12
        head, session, acked, _, _, id = packet.unpack("n6")
        flags = head >> 11
        @heard = now
        @session = session
        @acked = acked if flags & ACK > 0
        if flags & NEW_SESSION > 0
            @received = id
            return ack
        end
        return if flags & WANTS_ACK == 0 || @received.nil?
        if id == (@received + 1) % 0x8000
            @received = id
            commands(packet.byteslice(12..-1))
        end
        ack
    end

    def ack
        @socket.send([ACK << 11 | 12, @session, @received, 0, 0, 0].pack("n6"), 0)
    end

    # Turns the meters on for this connection only. The switcher sends none until it's asked
    def ask_for_levels
        @socket.send([WANTS_ACK << 11 | 24, @session, 0, 0, 0, @acked + 1, 12, 0, "SALN", 1].pack("n8a4Cx3"), 0)
    end

    def commands(data)
        while data.bytesize >= 8
            size = data.unpack("n").first
            return if size < 8
            command(data.byteslice(4, 4), data.byteslice(8, size - 8))
            data = data.byteslice(size..-1) || ""
        end
    end

    def command(name, data)
        case name
        when "InPr" then @inputs[data.unpack("n").first] = text(data.byteslice(2, 20))
        when "MPrp" then macro_name(data)
        when "PrgI" then say("me#{data.getbyte(0) + 1} pgm", input(data))
        when "PrvI" then say("me#{data.getbyte(0) + 1} pvw", input(data))
        when "AuxS" then say("aux#{data.getbyte(0) + 1}", input(data))
        when "DskS" then say("dsk#{data.getbyte(0) + 1}", data.getbyte(1) == 1 ? "on" : "off")
        when "MRPr" then macro(data)
        when "AMLv" then levels(data)
        when "InCm" then @ready = true
        end
    end

    def input(data)
        id = data.unpack("x2n").first
        "#{id} #{@inputs[id]}".strip
    end

    def macro_name(data)
        index, size = data.unpack("nx2n")
        @macros[index] = text(data.byteslice(8, size))
    end

    def macro(data)
        running, index = data.unpack("Cxn")
        say("macro", running & 1 == 1 ? "run #{index + 1} #{@macros[index]}".strip : "idle")
    end

    def text(bytes)
        bytes.unpack("Z*").first.force_encoding("UTF-8").scrub
    end

    def levels(data)
        count = data.unpack("n").first
        louder(:program, data.byteslice(4, 8))
        slot = data.byteslice(36, count * 2).unpack("n*").index(@wing_input)
        louder(:wing, data.byteslice(36 + count * 2 + slot * 16, 8)) if slot
    end

    def louder(what, pair)
        level = pair.unpack("N2").map { |side| side & 0xffffff }.max
        @loudest[what] = [@loudest[what] || 0, level].max
    end

    def report_audio
        line = @loudest.empty? ? "unreadable" : "program #{decibels(:program)} wing #{decibels(:wing)}"
        puts "#{Time.now.strftime("%H:%M:%S")} audio #{line}"
        @loudest = {}
        @window = now
    end

    def decibels(what)
        level = @loudest[what]
        return "none" if level.nil?
        level.zero? ? -120.0 : (20 * Math.log10(level / FULL_SCALE)).round(1)
    end

    def say(what, value)
        return if @last[what] == value
        @last[what] = value
        puts "#{Time.now.strftime("%H:%M:%S")} #{what} #{value}"
    end
end

$stdout.sync = true
AtemListener.new(ARGV[0], ARGV[1].to_i, ARGV[2].to_i).run
