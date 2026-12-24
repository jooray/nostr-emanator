package today.cypherpunk.emanator.data

import kotlinx.serialization.json.JsonElement
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class ModelsTest {
    @Test fun timeFormatNullMeansAutomatic() {
        assertEquals("24", AppJson.decodeFromString<UserSettings>("""{"time_format":"24"}""").timeFormat)
        assertNull(AppJson.decodeFromString<UserSettings>("""{"time_format":null}""").timeFormat)
        assertNull("a server from before the setting", AppJson.decodeFromString<UserSettings>("{}").timeFormat)
        // Automatic has to reach the server as an explicit null, not as a missing key.
        assertEquals("""{"time_format":null}""", AppJson.encodeToString(JsonElement.serializer(), ApiClient.toJson(mapOf("time_format" to null))))
    }

    @Test fun uploadTellsWhereTheFileIs() {
        val upload = AppJson.decodeFromString<Upload>(
            """{"id":1,"status":"completed","url":"https://a/x.jpg","servers":["a"],"skipped_servers":["b"],"metadata_removed":false,"imeta":["imeta"]}""",
        )
        assertEquals(StoredMedia(listOf("a"), listOf("b"), metadataRemoved = false), upload.stored)
        val old = AppJson.decodeFromString<Upload>("""{"id":1,"status":"pending","metadata_removed":null}""")
        assertEquals(StoredMedia(), old.stored)
    }

    @Test fun metaFromAnOlderServerMakesNoPromises() {
        val meta = AppJson.decodeFromString<Meta>("""{"api_version":1,"limits":{"upload_max_bytes":5},"media":{"max_edges":[0]}}""")
        assertNull(meta.media.cleansVideo)
        assertNull(meta.limits.imageMaxBytes)
        assertEquals(5L, meta.limits.uploadMaxBytes)
    }
}
