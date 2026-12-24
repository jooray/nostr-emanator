package today.cypherpunk.emanator.media

/**
 * Finding, and taking out, the media links in a post's text: the twin of the
 * web's app/javascript/lib/media_urls.js. What counts as the URL has to match
 * Nostr::MediaTags on the server, which looks a description up by it.
 */
object MediaLinks {
    // Spelled out, because \s means more characters on Android than on the server.
    private const val SPACE = """ \t\r\n\u000B\f"""
    private const val TRAILING = """.,;:!?)\]}'*_"""
    private val url = Regex("""https?://[^$SPACE<>"]+""")
    private val trailing = Regex("""[$TRAILING]+$""")
    private val image = Regex("""\.(jpe?g|png|gif|webp|avif)$""", RegexOption.IGNORE_CASE)
    private val video = Regex("""\.(mp4|webm|mov)$""", RegexOption.IGNORE_CASE)

    /** Linked pictures and videos, each once, in the order of the text. */
    fun find(text: String?): List<String> =
        url.findAll(text.orEmpty()).map { it.value.replace(trailing, "") }
            .filter { image.containsMatchIn(path(it)) || isVideo(it) }
            .distinct().toList()

    fun isVideo(url: String) = video.containsMatchIn(path(url))

    /**
     * Removes every occurrence with the whitespace around it, leaving what used
     * to separate the neighbours: a blank line stays a blank line.
     */
    fun remove(text: String, url: String): String {
        val token = Regex("""([$SPACE]*)${Regex.escape(url)}(?=[$TRAILING]*(?:[$SPACE<>"]|\z))([$SPACE]*)""")
        return token.replace(text) { match ->
            val (before, after) = match.destructured
            when {
                match.range.first == 0 && before.isEmpty() -> ""
                match.range.last == text.lastIndex -> ""
                weight(before) >= weight(after) -> before
                else -> after
            }
        }
    }

    private fun path(url: String) = url.substringBefore('?').substringBefore('#')

    private fun weight(space: String) = space.count { it == '\n' } * 1000 + space.length
}
