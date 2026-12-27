gem "minitest", "< 6"
ENV["MT_NO_PLUGINS"] = "1"
require "minitest/autorun"
require "minitest/mock"
require "json"
require "tmpdir"
require_relative "../page6/flow"
require_relative "../page6/edit"
require_relative "../page6/lighting_pc"

class Page6Test < Minitest::Test
    LAST_WEEK = {
        "Heaven" => "Cyan/White:fast", "Ask Me Why" => "247:fast", "I Know A Name" => "Misc Green:fast", "What A God" => "238:slow"
    }
    THIS_WEEK = {
        "That's My King" => "Cyan/White:fast", "The Battle Belongs" => "Misc Green:fast",
        "Always On Time" => "Red/Purple:med", "All My Worship" => "White/Tan:slow"
    }
    THIRD = { "All My Worship" => "Always On Time" }

    def fixture(name)
        JSON.parse(File.read(File.join(__dir__, "fixtures", "#{name}.json")))
    end

    def items(date)
        JSON.parse(File.read(File.join(__dir__, "fixtures", "plan-#{date}.json")), symbolize_names: true)[:items]
    end

    def live
        @live ||= Show.new(fixture("page6-2026-12-27-live"))
    end

    def flow(date = "2026-12-27", **options)
        Flow.new(live, items(date), **options)
    end

    def edit(flow)
        Edit.new(live, flow.rows, flow.macros)
    end

    def releases(flow, name)
        flow.macros[live.find(name)].grep(/RELEASE/).map { |line| live.name(line[/\d+/].to_i) }
    end

    def with_page(show, rows, macros = {})
        data = Marshal.load(Marshal.dump(show.data))
        data["MatrixV2"] = rows.map { |x, id| { "MatrixPage" => 6, "MatrixPosX" => x, "MatrixPosY" => -1, "MatrixCueListId" => id } }
        data["CueValuesV3"].each do |cue|
            lines = macros[cue["CueListId"]]
            cue["MacroData"] = lines.join("\n") if lines && cue["CueId"] == Show::SEGMENT_CONFIG
        end
        Show.new(data)
    end

    def test_last_week_builds_the_page_that_ran
        assert_equal Show.new(fixture("page6-2026-12-26-before")).rows, flow("2026-12-20", songs: LAST_WEEK).rows
    end

    def test_blank_songs_match_the_live_page
        assert_equal live.rows, flow.rows
        assert_empty edit(flow(after: THIRD)).stages
    end

    def test_a_song_moves_after_the_one_asked_for
        assert_equal ["Battle Belongs", "All My Worship", "Always On Time"], flow.slots[4, 3].map(&:title)
        assert_equal ["Battle Belongs", "Always On Time", "All My Worship"], flow(after: THIRD).slots[4, 3].map(&:title)
    end

    def test_blank_songs_are_skipped_in_the_release_chain
        assert_equal ["COLOR - 1 MIN Brand"], releases(flow, "COLOR - Prelim Brand")
        assert_equal ["COLOR - Prelim Brand"], releases(flow, "COLOR - Sermon Series")
        filled = flow(songs: THIS_WEEK.slice("Always On Time"))
        assert_equal ["COLOR - Prelim Brand"], releases(filled, "Red/Purple")
        assert_equal ["Red/Purple"], releases(filled, "COLOR - Sermon Series")
    end

    def test_every_filled_slot_releases_the_slot_before_it
        filled = flow(songs: THIS_WEEK, after: THIRD)
        order = ["COLOR - PreX Brand", "COLOR - 1 MIN Brand", "Cyan/White", "COLOR - Prelim Brand", "Misc Green", "Red/Purple",
                 "White/Tan", "COLOR - Sermon Series", "COLOR - Prayer Blue", "COLOR - PostX Brand"]
        assert_equal order, filled.slots.map { |slot| live.name(slot.id) }
        order.each_cons(2) { |before, name| assert_equal [before], releases(filled, name) }
    end

    def test_a_cuelist_in_two_slots_releases_both_slots_before_it
        built = flow("2026-12-20", songs: LAST_WEEK)
        assert_equal ["Cyan/White", "COLOR - Video Brand"], releases(built, "COLOR - Prelim Brand")
        before = Show.new(fixture("page6-2026-12-26-before"))
        prelim = live.find("COLOR - Prelim Brand")
        assert before.macros(prelim).sort == built.macros[prelim].sort
    end

    def test_the_first_slot_triggers_rel_utility
        assert_equal ["TRIGGER IntList 47", "TRIGGER IntList 2"], flow.macros[live.find("COLOR - PreX Brand")]
    end

    def test_song_speed_sets_the_trigger
        built = flow(songs: THIS_WEEK)
        segs = ["Misc Green", "Red/Purple", "White/Tan"].map { |name| built.macros[live.find(name)].first }
        assert_equal ["TRIGGER IntList 48", "TRIGGER IntList 49", "TRIGGER IntList 50"], segs
    end

    def test_power_down_stays_in_the_corner
        power_down = live.find("POWER DOWN")
        [flow, flow("2026-12-20"), flow(songs: THIS_WEEK)].each { |built| assert_equal power_down, built.rows[20] }
        moved = with_page(live, live.rows.except(20).merge(11 => power_down))
        change = Edit.new(moved, flow.rows, flow.macros)
        assert_equal [[11], { 20 => power_down }], [change.removes.keys, change.adds]
    end

    def test_placeholder_songs_leave_blank_slots
        plan = [
            { title: "Opening Worship Song", item_type: "item", service_position: "during" },
            { title: "Welcome", item_type: "item", service_position: "during" },
            { title: "Worship Song 1", item_type: "item", service_position: "during" },
            { title: "Worship Song 2", item_type: "item", service_position: "during" },
            { title: "Sermon", item_type: "item", service_position: "during" }
        ]
        assert_equal 3, Flow.new(live, plan).slots.count(&:song?)
    end

    def test_too_many_slots_never_reach_power_down
        songs = Array.new(16) { |i| { title: "Song #{i}", item_type: "song", service_position: "during" } }
        assert_raises(RuntimeError) { Flow.new(live, songs + items("2026-12-27").last(1)) }
    end

    def test_the_diff_only_has_what_changed
        change = edit(flow(songs: THIS_WEEK.slice("Always On Time"), after: THIRD))
        assert_empty change.removes
        assert_equal({ 6 => live.find("Red/Purple") }, change.adds)
        assert_equal [["Add-Button 6 6 236"],
                      ["Set-Macro 361 2 'TRIGGER IntList 49','RELEASE IntList 41'", "Set-Macro 72 2 'TRIGGER IntList 55','RELEASE IntList 361'"]],
                     change.stages.map(&:first)
    end

    def test_a_release_of_a_deleted_cuelist_is_not_a_change
        prayer = live.find("COLOR - Prayer Blue")
        assert_includes live.macros(prayer), "RELEASE IntList 134"
        refute_includes edit(flow).changed_segments, prayer
    end

    def test_stages_only_ever_send_the_three_edits
        change = edit(flow("2026-12-20", songs: LAST_WEEK))
        assert_equal %w[Add-Button Remove-Button Set-Macro], change.stages.flat_map(&:first).map { |line| line.split.first }.uniq.sort
    end

    def test_verify_stops_on_the_first_difference
        change = edit(flow(songs: THIS_WEEK))
        change.verify(with_page(live, change.rows, flow(songs: THIS_WEEK).macros))
        error = assert_raises(Onyx::Live::Mismatch) { change.verify(live) }
        assert_equal "x3 has nothing, expected Cyan/White", error.message
        error = assert_raises(Onyx::Live::Mismatch) { change.verify(with_page(live, change.rows)) }
        assert_match(/\ACOLOR - Prelim Brand has /, error.message)
    end

    def test_restore_puts_a_snapshot_back
        built = flow("2026-12-20", songs: LAST_WEEK)
        changed = with_page(live, built.rows, built.macros)
        change = Edit.restore(changed, live.snapshot(edit(built).ids))
        change.verify(live)
        refute_empty change.stages
        assert_empty Edit.restore(live, live.snapshot([])).stages
        assert_equal 20, change.undo_lines.grep(/Remove-Button/).size
    end

    def test_restore_refuses_another_page
        assert_raises(RuntimeError) { Edit.restore(live, live.data.merge("page" => 9, "MatrixV2" => [])) }
    end

    def test_reads_a_page6_show_through_the_runner
        LightingPC.stub(:run, JSON.generate(live.data)) do
            assert_equal live.rows, LightingPC.read.rows
            assert_empty LightingPC.read.stale_releases
        end
    end

    def test_onyx_live_only_writes_with_yes
        by_hand = File.join(__dir__, "fixtures", "page6-2026-12-27-by-hand.json")
        out, saved = cli("restore", by_hand, tool: "onyx-live")
        assert_match(/Dry run, nothing written/, out)
        refute_match(/SENT/, out)
        assert_empty saved
        out, saved = cli("restore", by_hand, "--yes", tool: "onyx-live")
        assert_match(/SENT/, out)
        assert_equal %w[.json .ps1], saved
    end

    def test_restore_refuses_another_show
        assert_raises(RuntimeError) { Edit.restore(live, live.data.merge("show" => "Easter")) }
    end

    def test_bad_songs_are_refused
        {
            { "Always On Time" => "Blue/Purple:slow" } => /more than one cuelist, use a number: 238, 241/,
            { "Always On Time" => "Red/Purple" } => /needs Palette:fast/,
            { "Always On Time" => "Plaid:fast" } => /Cuelist not found: Plaid/,
            { "Gratitude" => "Red/Purple:slow" } => /matches 0 of/,
            { "Always On Time" => "Red/Purple:slow", "Battle Belongs" => "Red/Purple:fast" } => /two speeds/,
            { "Always On Time" => "HYPE:fast" } => /no SEGMENT CONFIG/
        }.each { |songs, message| assert_match message, assert_raises(RuntimeError) { flow(songs: songs) }.message }
    end

    def test_warns_when_the_stage_timer_would_surprise
        built = flow(songs: { "Battle Belongs" => "Misc Green:med", "Always On Time" => "Red/Purple:fast" })
        assert_equal ["Battle Belongs opens its set on med, so TIME IN SET doesn't restart",
                      "Always On Time is fast inside a set, so TIME IN SET restarts there"], built.warnings
    end

    def by_hand
        @by_hand ||= Show.new(fixture("page6-2026-12-27-by-hand"))
    end

    def test_releases_line_up_after_a_hand_edit
        change = Edit.releases(by_hand)
        fixed = change.changed_segments.to_h { |id, lines| [by_hand.slots.key(id), lines.grep(Show::RELEASE).map { |line| by_hand.name(line[/\d+/].to_i) }] }
        assert_equal({
            3 => ["COLOR - 1 MIN Brand"], 4 => ["Yellow/Blue"], 5 => ["COLOR - Prelim Brand"], 6 => ["Orange/White"],
            7 => ["Cyan/Purple"], 8 => ["Magenta/White"], 9 => ["COLOR - Sermon Series"]
        }, fixed)
        assert_equal ["Set-Macro"], change.stages.flat_map(&:first).map { |line| line.split.first }.uniq
    end

    def test_releases_leave_everything_else_alone
        change = Edit.releases(by_hand)
        assert_equal by_hand.rows, change.rows
        refute_includes change.segments, by_hand.find("POWER DOWN")
        change.segments.each { |id, lines| assert_equal by_hand.macros(id).grep_v(Show::RELEASE), lines.grep_v(Show::RELEASE) }
    end

    def test_releases_leave_the_first_slot_alone
        prex, one_min = by_hand.slots.values.first(2)
        extra = with_page(by_hand, by_hand.rows, prex => by_hand.macros(prex) + ["RELEASE IntList 41", "RELEASE IntList 72"])
        change = Edit.releases(extra)
        refute_includes change.segments, prex
        assert_equal ["RELEASE IntList #{prex}"], change.segments[one_min].grep(Show::RELEASE)
        assert_equal Edit.releases(by_hand).changed_segments, change.changed_segments
    end

    def test_releases_of_a_cuelist_in_two_slots
        prelim, sermon, yellow = ["COLOR - Prelim Brand", "COLOR - Sermon Series", "Yellow/Blue"].map { |name| by_hand.find(name) }
        page = with_page(by_hand, { 1 => yellow, 2 => prelim, 4 => sermon, 5 => prelim })
        assert_equal ["RELEASE IntList #{yellow}", "RELEASE IntList #{sermon}"], Edit.releases(page).segments[prelim].grep(Show::RELEASE)
    end

    def test_releases_skip_a_slot_with_no_segment_config
        hype, prex = by_hand.find("HYPE"), by_hand.find("COLOR - PreX Brand")
        change = Edit.releases(with_page(by_hand, { 1 => hype, 2 => prex }))
        assert_equal({ prex => ["RELEASE IntList #{hype}"] }, change.segments.transform_values { |lines| lines.grep(Show::RELEASE) })
    end

    def test_verify_wants_the_deleted_release_gone
        change = Edit.releases(by_hand)
        prayer = by_hand.find("COLOR - Prayer Blue")
        change.verify(with_page(by_hand, by_hand.rows, change.segments))
        still_there = with_page(by_hand, by_hand.rows, change.segments.except(prayer))
        assert_match(/\ACOLOR - Prayer Blue has .*134/, assert_raises(Onyx::Live::Mismatch) { change.verify(still_there) }.message)
    end

    def test_releases_write_then_match_and_restore
        change = Edit.releases(by_hand)
        on_fake_pc(by_hand) do |sent|
            apply(change)
            assert_equal 7, sent.flatten.size
            assert_empty Edit.releases(LightingPC.read).stages
            apply(Edit.restore(LightingPC.read, by_hand.snapshot(change.ids)))
            assert_equal by_hand.macros(by_hand.find("Yellow/Blue")), LightingPC.read.macros(by_hand.find("Yellow/Blue"))
        end
    end

    def test_releases_only_write_with_yes
        out, saved = cli("releases", page: "page6-2026-12-27-by-hand")
        assert_match(/x6   235 Cyan\/Purple\n +release COLOR - Sermon Special -> Orange\/White\n/, out)
        assert_match(/Dry run, nothing written/, out)
        refute_match(/SENT/, out)
        assert_empty saved
        out, saved = cli("releases", "--yes", page: "page6-2026-12-27-by-hand")
        assert_match(/Stopped: SENT\nThe page may be half changed\. Put it back with/, out)
        assert_equal %w[.json .ps1], saved
    end

    def test_desktop_is_copied_then_tried_with_an_n
        sent = []
        copy = ->(*args) { sent << args and ["", Struct.new(:success?).new(true)] }
        Dir.mktmpdir do |dir|
            made = Open3.stub(:capture2e, copy) { LightingPC.stub(:run_on_desktop, ->(script) { script }) { LightingPC.install_desktop(dir) } }
            assert_equal LightingPC.desktop.shortcuts, made
            assert_equal ["Fix Page 6 Releases.cmd", "Undo Page 6 Fix.cmd", "Page 6 Files"].map { |name| File.join(dir, name) } + ["gpc-lighting:Desktop/"], sent.first.last(4)
            assert_equal ["Fix Page 6 Releases.cmd", "Page 6 Files", "Undo Page 6 Fix.cmd"], Dir.children(dir).sort
            assert_match(/^try \{ Update-Releases 6 200 20 /, File.read(File.join(dir, "Page 6 Files", "releases.ps1")))
        end
        LightingPC.stub(:run, ->(script) { script }) { assert_equal "'n' | cmd /c \"$HOME\\Desktop\\Fix Page 6 Releases.cmd\"", LightingPC.try_desktop }
    end

    def test_run_on_desktop_says_what_went_wrong_there
        sent = nil
        reply = ->(text) { ->(script) { sent = script and text } }
        LightingPC.stub(:run, reply["made\n"]) { assert_equal "made\n", LightingPC.run_on_desktop("'100% it''s fine'") }
        assert_includes sent[/FromBase64String\('(.*?)'\)/, 1].unpack1("m"), "\n'100% it''s fine'\n"
        LightingPC.stub(:run, reply["FAILED fix.ico is missing"]) do
            assert_equal "On the desktop of gpc-lighting: fix.ico is missing", assert_raises(RuntimeError) { LightingPC.run_on_desktop("") }.message
        end
    end

    def on_fake_pc(show = live, ignore: nil)
        rows = show.rows.dup
        macros = {}
        sent = []
        page = -> { with_page(show, rows, macros) }
        send_lines = lambda do |script|
            sent << script.lines.map(&:chomp).grep(/\A(Remove-Button|Add-Button|Set-Macro) \d/)
            sent.last.grep_v(ignore || /\A\z/).each do |line|
                case line
                when /\ARemove-Button 6 (\d+)\z/ then rows.delete($1.to_i)
                when /\AAdd-Button 6 (\d+) (\d+)\z/ then rows[$1.to_i] = show.find($2)
                when /\ASet-Macro (\d+) \d+ (.+)\z/ then macros[$1.to_i] = $2.delete("'").split(",")
                end
            end
        end
        runner = Object.new
        runner.define_singleton_method(:run) do |script|
            script.include?("CueValuesV3") ? JSON.generate(page.call.data) : send_lines.call(script)
        end
        @onyx = Onyx::Live.new(runner)
        LightingPC.stub(:read, page) { @onyx.stub(:sleep, nil) { yield sent } }
    end

    def apply(edit)
        Dir.mktmpdir { |dir| @onyx.write(edit, dir: dir) }
    end

    def test_apply_removes_adds_then_sets_macros
        change = edit(flow("2026-12-20", songs: LAST_WEEK))
        on_fake_pc do |sent|
            apply(change)
            assert_equal [["Remove-Button"], ["Add-Button"], ["Set-Macro"]], sent.map { |lines| lines.map { |line| line.split.first }.uniq }
        end
    end

    def test_apply_stops_at_the_stage_that_did_not_take
        change = edit(flow("2026-12-20", songs: LAST_WEEK))
        { /\ARemove-Button 6 8/ => 1, /\AAdd-Button 6 3 / => 2, /\ASet-Macro 72 / => 3 }.each do |ignore, stages|
            on_fake_pc(ignore: ignore) do |sent|
                assert_raises(Onyx::Live::Mismatch) { apply(change) }
                assert_equal stages, sent.size
            end
        end
    end

    def cli(*args, page: "page6-2026-12-27-live", tool: "onyx-page6")
        fake = <<~RUBY
            require "#{File.expand_path("../page6/lighting_pc", __dir__)}"
            LightingPC.define_singleton_method(:run) do |script|
                raise "SENT" unless script == Onyx::Live::Script.read_show
                File.read("#{__dir__}/fixtures/#{page}.json")
            end
        RUBY
        Dir.mktmpdir do |dir|
            File.write("#{dir}/fake.rb", fake)
            out, = Open3.capture2e(RbConfig.ruby, "-r#{dir}/fake.rb", File.expand_path("../#{tool}", __dir__), *args, "--dir", "#{dir}/snapshots")
            [out, Dir.children(dir).include?("snapshots") ? Dir.children("#{dir}/snapshots").map { |f| File.extname(f) }.sort : []]
        end
    end

    def test_nothing_is_sent_without_yes
        before = File.join(__dir__, "fixtures", "page6-2026-12-26-before.json")
        out, saved = cli("restore", before)
        assert_match(/Dry run, nothing written/, out)
        refute_match(/SENT/, out)
        assert_empty saved
        out, saved = cli("restore", before, "--yes")
        assert_match(/Stopped: SENT\nThe page may be half changed\. Put it back with/, out)
        assert_equal %w[.json .ps1], saved
    end
end
