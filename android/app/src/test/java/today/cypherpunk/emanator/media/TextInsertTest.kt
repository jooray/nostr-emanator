package today.cypherpunk.emanator.media

import org.junit.Assert.assertEquals
import org.junit.Test

class TextInsertTest {
    private val url = "https://blossom.example/abc.jpg"

    @Test fun intoEmptyText() {
        assertEquals(TextInsert.Result(url, url.length), TextInsert.insert("", 0, url))
    }

    @Test fun addsSpacesOnlyWhereNeeded() {
        assertEquals("gm $url", TextInsert.insert("gm", 2, url).text)
        assertEquals("gm $url", TextInsert.insert("gm ", 3, url).text)
        assertEquals("a $url b", TextInsert.insert("ab", 1, url).text)
        assertEquals("a $url b", TextInsert.insert("a b", 2, url).text)
    }

    @Test fun clampsAPositionPastTheEnd() {
        val result = TextInsert.insert("hi", 40, url)
        assertEquals("hi $url", result.text)
        assertEquals(result.text.length, result.caret)
    }

    @Test fun caretMovesPastTheInsertionSoTheNextLandsAfterIt() {
        val first = TextInsert.insert("x", 1, url)
        val second = TextInsert.insert(first.text, first.caret, "u2")
        assertEquals("x $url u2", second.text)
    }

    @Test fun thePlaceFollowsEditsMadeWhileUploading() {
        val text = "Morning $url at the pier"
        val point = "Morning $url".length
        val removed = MediaLinks.remove(text, url)
        assertEquals("Morning at the pier", removed)
        assertEquals("Morning u2 at the pier", TextInsert.insert(removed, TextInsert.follow(text, removed, point), "u2").text.replace("  ", " "))
        assertEquals(5, TextInsert.follow("one two", "one, two", 4))
        assertEquals(3, TextInsert.follow("one two", "one two three", 3))
        assertEquals(0, TextInsert.follow("one two", "", 5))
        assertEquals(4, TextInsert.follow("aaaa", "aaaaa", 4))
    }
}
