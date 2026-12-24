package today.cypherpunk.emanator.ui

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test
import today.cypherpunk.emanator.data.AppJson
import today.cypherpunk.emanator.ui.screens.compose.DraftMedia

class DraftMediaTest {
    private val web = mapOf("a" to "from the web")

    @Test fun anOldDraftNeitherHidesNorUndoesWhatTheWebAdded() {
        val draft = DraftMedia(edits = mapOf("b" to "from the phone"), saved = web)
        assertEquals(web + ("b" to "from the phone"), draft.alts)
        assertEquals(draft.alts, draft.toSend())
    }

    @Test fun nothingDescribedHereSendsNothing() {
        assertNull(DraftMedia(saved = web).toSend())
        assertNull(DraftMedia(edits = mapOf("a" to "from the web", "b" to ""), saved = web).toSend())
    }

    @Test fun clearingADescriptionIsSent() {
        assertEquals(mapOf("a" to ""), DraftMedia(edits = mapOf("a" to ""), saved = web).toSend())
    }

    @Test fun theStoredDraftHoldsOnlyWhatWasDescribedHere() {
        val json = AppJson.encodeToString(DraftMedia.serializer(), DraftMedia(edits = mapOf("b" to "x"), saved = web))
        assertFalse(json, json.contains("from the web"))
        assertEquals(mapOf("b" to "x"), AppJson.decodeFromString(DraftMedia.serializer(), json).edits)
    }
}
