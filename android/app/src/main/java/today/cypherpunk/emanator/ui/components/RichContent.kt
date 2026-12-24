package today.cypherpunk.emanator.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withLink
import androidx.compose.ui.unit.dp
import coil3.compose.AsyncImage
import today.cypherpunk.emanator.R
import today.cypherpunk.emanator.data.Reference
import today.cypherpunk.emanator.media.MediaLinks
import today.cypherpunk.emanator.media.VideoFrame
import today.cypherpunk.emanator.ui.theme.LocalConsole
import today.cypherpunk.emanator.ui.theme.Type
import today.cypherpunk.emanator.util.Links

private val UrlPattern = Regex("""https?://[^\s<>"']+""")

/**
 * Post or message text, as the web renders it: `nostr:` references replaced by
 * the names the server resolved (tap = open in a Nostr app), links tappable,
 * quoted notes shown inline, and picture and video links previewed as
 * thumbnails. [videoFrames] is for our own posts: a stranger's video gets a
 * plain tile, so opening a message never downloads and decodes it.
 */
@Composable
fun RichContent(
    content: String?,
    references: List<Reference> = emptyList(),
    modifier: Modifier = Modifier,
    style: TextStyle = Type.body,
    maxLines: Int = Int.MAX_VALUE,
    showMedia: Boolean = true,
    mediaAlts: Map<String, String> = emptyMap(),
    videoFrames: Boolean = false,
) {
    val context = LocalContext.current
    val c = LocalConsole.current
    val text = content.orEmpty()
    val linkStyle = TextLinkStyles(SpanStyle(color = c.amberText, fontWeight = FontWeight.Medium))

    val annotated: AnnotatedString = remember(text, references, c) {
        buildAnnotatedString {
            data class Span(val start: Int, val end: Int, val label: String, val onClick: () -> Unit)
            val spans = mutableListOf<Span>()
            references.forEach { ref ->
                var index = text.indexOf(ref.match)
                while (index >= 0) {
                    spans += Span(index, index + ref.match.length, ref.label) {
                        Links.openNostr(context, ref.identifier, ref.url)
                    }
                    index = text.indexOf(ref.match, index + ref.match.length)
                }
            }
            UrlPattern.findAll(text).forEach { m ->
                val url = m.value.trimEnd('.', ',', ')')
                val end = m.range.first + url.length
                if (spans.none { it.start < end && m.range.first < it.end }) {
                    spans += Span(m.range.first, end, url) { Links.openUrl(context, url) }
                }
            }
            var cursor = 0
            spans.sortedBy { it.start }.forEach { span ->
                if (span.start < cursor) return@forEach
                append(text.substring(cursor, span.start))
                withLink(LinkAnnotation.Clickable(span.label, linkStyle) { span.onClick() }) { append(span.label) }
                cursor = span.end
            }
            append(text.substring(cursor))
        }
    }

    Column(modifier, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(annotated, style = style, color = c.text, maxLines = maxLines, overflow = TextOverflow.Ellipsis)

        if (showMedia) {
            references.filter { it.quote != null }.forEach { ref ->
                QuoteCard(ref.quote!!.author, ref.quote.content) { Links.openNostr(context, ref.identifier, ref.url) }
            }
            val media = remember(text) { MediaLinks.find(text) }
            if (media.isNotEmpty()) {
                Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    media.forEach { url -> MediaThumb(url, mediaAlts[url], videoFrame = videoFrames) }
                }
            }
        }
    }
}

/** A picture or video in the text; tapping opens the file. */
@Composable
fun MediaThumb(url: String, description: String?, modifier: Modifier = Modifier, videoFrame: Boolean = false) {
    val context = LocalContext.current
    val c = LocalConsole.current
    val video = MediaLinks.isVideo(url)
    val label = description?.ifBlank { null } ?: stringResource(if (video) R.string.media_video else R.string.media_picture)
    Box(
        modifier.size(96.dp).background(c.panel).border(1.dp, c.rule).clickable { Links.openUrl(context, url) },
        contentAlignment = Alignment.Center,
    ) {
        if (!video || videoFrame) {
            AsyncImage(
                if (video) VideoFrame(url) else url, contentDescription = label, contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize(),
            )
        }
        if (video) {
            Icon(
                Icons.Filled.PlayArrow, contentDescription = if (videoFrame) null else label, tint = Color.White,
                modifier = Modifier.background(Color.Black.copy(alpha = 0.6f), CircleShape).padding(6.dp),
            )
        }
    }
}

@Composable
fun QuoteCard(author: String?, content: String, onClick: () -> Unit) {
    val c = LocalConsole.current
    Column(
        Modifier.fillMaxWidth().background(c.panel).border(1.dp, c.rule).clickable(onClick = onClick).padding(10.dp),
    ) {
        author?.let { Text(it.uppercase(), style = Type.slug, color = c.amberText) }
        Text(content, style = Type.small, color = c.legend, maxLines = 5, overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(top = 4.dp))
    }
}
