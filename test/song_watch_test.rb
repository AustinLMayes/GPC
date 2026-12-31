gem "minitest", "< 6"
ENV["MT_NO_PLUGINS"] = "1"
require "minitest/autorun"
require_relative "../pco/song_watch"

class SongWatchTest < Minitest::Test
    def item(title, type = "item", key = nil) = { title: title, item_type: type, key_name: key }

    def template(*songs)
        [item("CORPORATE WORSHIP", "header"), *songs, item("PRAYER", "header"), item("Opening Prayer/Exhortation"),
         item("CORPORATE PRAYER", "header"), item("Praying Through Scripture"), item("Song Reprise"), item("Dismissal")]
    end

    def placeholders = [item("Song 1"), item("Song 2"), item("Song 3")]

    def test_the_bare_template_has_no_songs
        items = template(*placeholders)
        assert_empty SongWatch.songs(items)
        refute SongWatch.ready?(items)
    end

    def test_one_song_of_three_still_waits
        refute SongWatch.ready?(template(item("First", "song", "G"), item("Song 2"), item("Song 3")))
    end

    def test_three_songs_are_ready_with_a_second_copy_of_the_template_left_in
        items = template(item("First", "song", "G"), item("Second", "song", "D"), item("Third", "song", "A")) + template(*placeholders)
        assert SongWatch.ready?(items)
        assert_equal ["First, G", "Second, D", "Third, A"], SongWatch.songs(items)
    end

    def test_a_renamed_item_under_worship_counts_as_a_song
        assert SongWatch.ready?(template(item("First"), item("Second"), item("Third")))
    end

    def test_every_copy_of_a_song_is_remembered_with_the_key_it_was_announced_in
        items = template(item("First", "song", "G"), item("First", "song"), item("Song 2")).each_with_index.map { |entry, i| entry.merge(id: i.to_s) }
        assert_equal({ "1" => ["First", "G"], "2" => ["First", nil] }, SongWatch.announced(items))
        assert_equal ["25", "G"], SongWatch.heard_as(items[1].merge(song_id: "25"))
    end

    def test_fewer_songs_are_ready_once_no_placeholder_is_left
        assert SongWatch.ready?([item("CORPORATE WORSHIP", "header"), item("First", "song"), item("Second", "song")])
    end
end
