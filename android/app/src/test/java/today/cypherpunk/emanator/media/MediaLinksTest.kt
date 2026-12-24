package today.cypherpunk.emanator.media

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

// The same rules as app/javascript/lib/media_urls.js and Nostr::MediaTags.
class MediaLinksTest {
    private val photo = "https://a.example/one.jpg"
    private val clip = "https://a.example/two.mp4"

    @Test fun findsPicturesAndVideosOnceInOrder() {
        assertEquals(listOf(clip, photo), MediaLinks.find("$clip and $photo, again $photo."))
        assertEquals(emptyList<String>(), MediaLinks.find("https://a.example/page and file.jpg"))
        assertEquals(emptyList<String>(), MediaLinks.find(null))
    }

    @Test fun punctuationAfterALinkIsNotPartOfIt() {
        listOf(".", ",", "!", "?)", "**", "'", "}").forEach {
            assertEquals(it, listOf(photo), MediaLinks.find("($photo$it next"))
        }
        assertEquals(listOf("$photo?w=5#x"), MediaLinks.find("$photo?w=5#x"))
    }

    @Test fun onlyPlainSpaceEndsALink() {
        // A no-break space is part of the URL for the server, so it is here too.
        assertEquals(emptyList<String>(), MediaLinks.find("$photo\u00A0next"))
    }

    @Test fun tellsVideos() {
        assertTrue(MediaLinks.isVideo("https://a.example/x.MOV?t=1"))
        assertFalse(MediaLinks.isVideo(photo))
    }

    @Test fun removingKeepsWhatSeparatedTheNeighbours() {
        assertEquals("before after", MediaLinks.remove("before $photo after", photo))
        assertEquals("before\n\nafter", MediaLinks.remove("before\n\n$photo\nafter", photo))
        assertEquals("before", MediaLinks.remove("before\n\n$photo", photo))
        assertEquals("after", MediaLinks.remove("$photo\n\nafter", photo))
        assertEquals("", MediaLinks.remove(photo, photo))
        assertEquals("a b c", MediaLinks.remove("a $photo b $photo c", photo))
    }

    @Test fun removingLeavesLongerLinksAlone() {
        assertEquals("$photo.png", MediaLinks.remove("$photo.png $photo", photo))
        assertEquals("$photo?w=1", MediaLinks.remove("$photo?w=1", photo))
    }
}
