ENV["TZ"] = "America/Chicago"
gem "minitest", "< 6"
ENV["MT_NO_PLUGINS"] = "1"
require "minitest/autorun"
require_relative "saved_plan"
require_relative "../pco/plan_diff"

class PlanDiffTest < Minitest::Test
    include SavedPlan

    SONG = "1271317967"
    KEYED = "1265652917"

    def setup
        @before = sunday
        @after = sunday
    end

    def sunday = copy_of(saved)

    def lines(before = @before, after = @after, **told) = PlanDiff.lines(before, after, **told)

    def texts(...) = lines(...).map(&:text)

    def item(id) = @after[:items].find { |i| i[:id] == id }

    def person(position, status = nil)
        @after[:people].find { |p| p[:position] == position && (status.nil? || p[:status] == status) }
    end

    def new_item(id, title, type = "item", key = nil)
        { id: id, title: title, item_type: type, key_name: key, arrangement: nil, sequence: nil, notes: [] }
    end

    def assert_said(text, push:)
        found = lines
        assert_equal [[text, push]], found.map { |line| [line.text, line.push] }
    end

    def test_the_same_plan_says_nothing
        assert_empty lines
    end

    def test_the_two_spare_copies_of_the_order_are_one_line_each_way
        single = @after.merge(items: @after[:items].first(18))
        assert_equal ["the order was added 2 more times"], texts(single, @after)
        assert_equal ["2 extra copies of the order were taken out"], texts(@after, single)
        one = @after.merge(items: @after[:items].first(34))
        assert_equal ["the order was added again"], texts(single, one)
        assert_equal ["an extra copy of the order was taken out"], texts(one, single)
    end

    def test_a_song_added_with_the_copies_still_has_its_own_line
        single = @after.merge(items: @after[:items].first(18))
        @after[:items].insert(16, new_item("new", "Gratitude", "song", "B"))
        assert_equal ["Gratitude added, key B", "the order was added 2 more times"], texts(single, @after)
        @after[:items].delete_at(16)
        @after[:items].insert(18, new_item("new", "Gratitude", "song", "B"))
        assert_equal ["Gratitude added, key B", "the order was added 2 more times"], texts(single, @after)
    end

    def test_a_song_in_the_middle_of_a_copy_still_has_its_own_line
        single = @after.merge(items: @after[:items].first(18))
        @after[:items].insert(25, new_item("new", "Gratitude", "song", "B"))
        assert_equal ["Gratitude added, key B", "the order was added 2 more times"], texts(single, @after)
        assert_equal ["Gratitude taken out", "2 extra copies of the order were taken out"], texts(@after, single)
        @after[:items][25] = new_item("new", "Offertory Song", "item")
        assert_equal ["Offertory Song added", "the order was added 2 more times"], texts(single, @after)
    end

    def test_the_filled_order_leaving_a_blank_one_names_its_songs
        blank = @after.merge(items: @after[:items].drop(18))
        songs = ["Only King Forever", "None Like Jehovah", "God I'm Just Grateful", "Worthy Of My Song", "You Deserve The Glory"]
        assert_equal [*songs.map { |song| "#{song} taken out" }, "an extra copy of the order was taken out"], texts(@after, blank)
        added = texts(blank, @after)
        assert_equal ["Only King Forever added, key C", "the order was added again"], [added.first, added.last]
        assert_equal 6, added.size
    end

    def test_a_song_taken_out_pushes_even_while_songs_are_waited_for
        @after[:items].reject! { |i| i[:id] == SONG }
        [:waiting, { SONG => ["25234661", nil] }].each do |announced|
            assert_equal [["You Deserve The Glory taken out", true]], lines(announced: announced).map(&:to_a)
        end
    end

    def test_part_of_the_order_isnt_a_copy
        @after[:items].slice!(7, 7)
        assert_equal ["None Like Jehovah taken out", "God I'm Just Grateful taken out", "Announcements taken out", "Offering taken out",
                      "Children's Dismissal taken out", "Corporate Worship section taken out", "Call To Worship taken out"], texts
    end

    def test_a_prayer_night_with_repeated_headers_counts_its_copies
        night = [%w[Preservice\ Experience header], %w[Preservice\ Experience item], %w[CORPORATE\ WORSHIP header], %w[Song\ 1 item], %w[PRAYER header],
                 %w[Opening\ Prayer/Exhortation item], %w[CORPORATE\ WORSHIP header], %w[Song\ 2 item], %w[PERSONAL\ PRAYER\ TIME header], %w[Dismissal item]]
        copies = ->(n) { @before.merge(items: Array.new(n) { |i| night.each_with_index.map { |(title, type), j| new_item("#{i}-#{j}", title, type) } }.flatten) }
        assert_equal ["the order was added again"], texts(copies.(1), copies.(2))
        assert_equal ["the order was added 2 more times"], texts(copies.(1), copies.(3))
        assert_equal ["2 extra copies of the order were taken out"], texts(copies.(3), copies.(1))
    end

    def test_a_note_written_with_a_new_name_is_said_too
        item(KEYED).merge!(title: "Gratitude", notes: ["Person: Worship Team", "Soloist: Avery Ash"])
        assert_equal ["Only King Forever is now Gratitude, key C", "Gratitude note: Soloist: Avery Ash"], texts
    end

    def test_a_time_with_a_new_name_or_kind
        rehearsal = @after[:times].find { |t| t[:type] == "rehearsal" }
        rehearsal[:type] = "other"
        assert_said "Worship Team Rehearsal and Sound Check was listed as rehearsal and is other now", push: true
        rehearsal[:name] = "Tech Run"
        assert_said "Worship Team Rehearsal and Sound Check is now called Tech Run", push: true
    end

    def test_the_plans_own_title_is_a_card_only
        @after = @after.merge(title: "Vision Sunday")
        assert_said "the plan is called Vision Sunday now", push: false
    end

    def test_leaving_a_production_spot_pushes_and_going_back_to_unconfirmed_says_so
        who = person("VISUALS - Lighting")
        who[:status] = "U"
        assert_said "#{who[:name]} is unconfirmed for Lighting now", push: true
        @after = sunday
        who = person("VISUALS - Lighting")
        who[:position] = "STAGE - Stage Hand"
        assert_said "#{who[:name]} moved from Lighting to Stage Hand", push: true
    end

    def test_a_copy_swapped_for_an_identical_one_says_nothing
        @after[:items].last(16).each { |i| i[:id] = "again-#{i[:id]}" }
        assert_empty lines
    end

    def test_a_song_added_says_whether_its_key_is_set
        @before[:items].reject! { |i| i[:id] == SONG }
        assert_said "You Deserve The Glory added, key not set", push: true
        item(SONG)[:key_name] = "Db"
        assert_said "You Deserve The Glory added, key D flat", push: true
    end

    def test_an_item_and_a_section_added_and_taken_out
        @after[:items].insert(8, new_item("n1", "Baby Dedication"))
        assert_said "Baby Dedication added", push: true
        @after[:items][8] = new_item("n1", "Baptism", "header")
        assert_said "Baptism section added", push: true
        @after = sunday
        @after[:items].delete_at(7)
        assert_said "Announcements taken out", push: true
    end

    def test_many_unrelated_items_are_one_line
        titles = ["Baby Dedication", "Testimony", "Game", "Skit", "Video", "Giveaway", "Baptism"]
        titles.each_with_index { |title, i| @after[:items].insert(8 + i, new_item("n#{i}", title)) }
        assert_said "7 items added: Baby Dedication, Testimony, Game and 4 more", push: true
    end

    def test_a_first_order_in_an_empty_plan_is_one_line
        @before[:items] = []
        @after[:items] = @after[:items].last(16)
        assert_said "the order was added, 16 items", push: true
    end

    def test_a_moved_item_names_what_it_follows
        moved = @after[:items].delete_at(8)
        @after[:items].insert(6, moved)
        assert_said "Offering moved to after Preliminaries", push: true
        @after = sunday
        @after[:items].unshift(@after[:items].delete_at(8))
        assert_said "Offering moved to the top", push: true
    end

    def test_a_new_order_all_round_is_one_line
        @after[:items] = @after[:items].first(18).reverse + @after[:items].drop(18)
        found = texts
        assert_equal 1, found.size
        assert_match(/\A\d+ items moved: .+ and \d+ more\z/, found.first)
    end

    def test_an_added_item_doesnt_make_the_rest_look_moved
        @after[:items].unshift(new_item("n1", "Countdown"))
        assert_said "Countdown added", push: true
    end

    def test_a_renamed_item
        item("1265652919")[:title] = "Welcome and Prayer"
        assert_said "Welcome is now Welcome and Prayer", push: true
    end

    def test_a_placeholder_renamed_to_a_song_says_its_key_once
        slot = item("1271220391")
        slot.merge!(title: "Gratitude", item_type: "song", key_name: "F#m", arrangement: "v1")
        assert_said "Worship Song 1 is now Gratitude, key F sharp minor", push: true
    end

    def test_a_key_set_changed_and_cleared
        item(SONG)[:key_name] = "Db"
        assert_said "You Deserve The Glory key set to D flat", push: true
        @after = sunday
        item(KEYED)[:key_name] = "Bb"
        assert_said "Only King Forever key changed from C to B flat", push: true
        item(KEYED)[:key_name] = nil
        assert_said "Only King Forever key was C and isn't set now", push: true
    end

    def test_an_arrangement_or_a_song_note_pushes_and_another_items_note_doesnt
        item(KEYED)[:arrangement] = "Acoustic"
        assert_said "Only King Forever arrangement is now Acoustic", push: true
        @after = sunday
        item(KEYED)[:sequence] = "Verse 1, Chorus 1"
        assert_said "Only King Forever verses and choruses are in a new order", push: true
        @after = sunday
        item(SONG)[:notes] += ["Soloist: Avery Ash"]
        assert_said "You Deserve The Glory note: Soloist: Avery Ash", push: true
        @after = sunday
        item("1265652919")[:notes] = ["1. Greet\n2. Pray"]
        assert_said "Welcome note: 1. Greet 2. Pray", push: false
        item(SONG)[:notes] = []
        assert_includes texts, "a note was taken off You Deserve The Glory"
    end

    def test_times_are_in_church_time
        @after[:times].find { |t| t[:type] == "service" }.merge!(starts_at: "2027-01-03T16:30:00Z")
        assert_said "service starts at 10:30 AM instead of 10:00 AM", push: true
        @after = sunday
        @after[:times].find { |t| t[:type] == "service" }.merge!(starts_at: "2027-01-04T01:00:00Z", ends_at: "2027-01-04T03:00:00Z")
        assert_equal ["service starts at 7:00 PM instead of 10:00 AM", "service ends at 9:00 PM instead of 12:00 PM"], texts
        @after = sunday
        @after[:times].find { |t| t[:type] == "service" }.merge!(starts_at: "2027-01-05T01:00:00Z")
        assert_said "service starts Monday, January 4 at 7:00 PM instead of Sunday, January 3 at 10:00 AM", push: true
    end

    def test_a_rehearsal_added_and_taken_off
        rehearsal = @after[:times].find { |t| t[:type] == "rehearsal" }
        @after[:times] -= [rehearsal]
        assert_said "Worship Team Rehearsal and Sound Check on Sunday, January 3 at 8:15 AM was taken off", push: true
        @before, @after = @after, @before
        assert_said "Worship Team Rehearsal and Sound Check added, Sunday, January 3 at 8:15 AM", push: true
    end

    def test_plan_notes_go_on_the_card_only
        noted = saved
        noted["notes"]["data"] << noted["a_plan_note"]
        @after = copy_of(noted)
        assert_said "plan note added, Audio/Visual/Lighting: Haze on for the whole set", push: false
        @before = @after
        @after = @after.merge(notes: [@before[:notes].first.merge(content: "No haze")])
        assert_said "plan note changed, Audio/Visual/Lighting: No haze", push: false
        @after = @after.merge(notes: [])
        assert_said "plan note taken off, Audio/Visual/Lighting: Haze on for the whole set", push: false
    end

    def test_production_people_push_and_everyone_else_goes_on_the_card
        [["AUDIO - Front of House", "Front of House"], ["VISUALS - Lighting", "Lighting"], ["VISUALS - ProPresenter", "ProPresenter"],
         ["CAMS - Switcher", "Switcher"], ["CAMS - 1 (Booth Left)", "Camera 1 (Booth Left)"]].each do |position, said|
            @after = sunday
            who = person(position)
            who[:status] = "D"
            assert_said "#{who[:name]} declined #{said}", push: true
        end
        ["Drums", "BGV Mic 1", "STAGE - Stage Hand"].each do |position|
            @after = sunday
            person(position)[:status] = "D"
            assert_equal [false], lines.map(&:push), position
        end
    end

    def test_people_on_other_teams_are_never_said
        ["First Impressions", "Cafe", "Platform", "Children's", "Parking", nil].each do |team|
            @before, @after = sunday, sunday
            [@before, @after].each { |plan| plan[:people].find { |p| p[:position] == "Lighting" || p[:position] == "VISUALS - Lighting" }[:team] = team }
            who = person("VISUALS - Lighting")
            who[:status] = "D"
            assert_empty lines, team.inspect
            @after[:people].delete(who)
            assert_empty lines, team.inspect
            assert_empty lines(@after, @before), team.inspect
        end
    end

    def test_a_move_between_a_watched_team_and_another_is_still_said
        singer = person("BGV Mic 1")
        singer.merge!(position: "Cashier", team: "Cafe")
        assert_said "#{singer[:name]} moved from BGV Mic 1 to Cashier", push: false
        @before, @after = @after, @before
        assert_said "#{singer[:name]} moved from Cashier to BGV Mic 1", push: false
        @before, @after = sunday, sunday
        who = person("VISUALS - Lighting")
        who.merge!(position: "Cashier", team: "Cafe")
        assert_said "#{who[:name]} moved from Lighting to Cashier", push: true
        who[:id] = "again"
        assert_said "#{who[:name]} taken off Lighting", push: true
        @before, @after = @after, @before
        assert_said "#{who[:name]} added to Lighting, confirmed", push: true
    end

    def test_a_team_it_doesnt_know_is_named
        assert_empty PlanDiff.unknown_teams(@after[:people])
        others = ["Platform", "Children's", "Worship Band", "Worship Band", nil].map { |team| { team: team } }
        assert_equal ["Worship Band", "no team"], PlanDiff.unknown_teams(@after[:people] + others)
    end

    def test_people_added_taken_off_confirmed_and_moved
        who = person("CAMS - Switcher")
        who[:status] = "C"
        assert_said "#{who[:name]} confirmed Switcher", push: true
        @after[:people].delete(who)
        assert_said "#{who[:name]} taken off Switcher", push: true
        @before, @after = @after, @before
        assert_said "#{who[:name]} added to Switcher, not confirmed yet", push: true
        @before = sunday
        @after = sunday
        singer = person("BGV Mic 1")
        singer.merge!(position: "AUDIO - Front of House", team: "Production Team")
        assert_said "#{singer[:name]} moved from BGV Mic 1 to Front of House", push: true
    end

    def test_a_person_scheduled_again_in_the_same_spot_isnt_a_change
        @after[:people].each { |p| p[:id] = "again-#{p[:id]}" }
        assert_empty lines
    end

    def test_songs_the_song_watcher_is_waiting_for_stay_off_the_phone
        @before[:items] = [new_item("h", "CORPORATE WORSHIP", "header"), new_item("s1", "Song 1"), new_item("p", "Dismissal")]
        @after[:items] = [new_item("h", "CORPORATE WORSHIP", "header"), new_item("g", "Gratitude", "song", "B"), new_item("p", "Dismissal")]
        assert_equal [["Gratitude added, key B", true], ["Song 1 taken out", true]], lines.map(&:to_a)
        assert_equal [false, false], lines(announced: :waiting).map(&:push)
        assert_equal [false, false], lines(announced: { "g" => ["Gratitude", "B"] }).map(&:push)
        assert_equal [true, false], lines(announced: { "g" => ["Gratitude", "A"] }).map(&:push)
        assert_equal [true, false], lines(announced: { "g" => ["Goodness Of God", "B"] }).map(&:push)
    end

    def test_a_key_already_announced_doesnt_push_again_but_a_later_one_does
        item(SONG)[:key_name] = "Db"
        assert_equal [false], lines(announced: { SONG => ["25234661", "Db"] }).map(&:push)
        @before, @after = @after, sunday
        item(SONG)[:key_name] = "D"
        assert_equal [true], lines(announced: { SONG => ["25234661", "Db"] }).map(&:push)
    end

    def test_an_order_change_still_pushes_while_songs_are_waited_for
        @after[:items].insert(8, new_item("n1", "Baby Dedication"))
        assert_equal [true], lines(announced: :waiting).map(&:push)
    end
end
