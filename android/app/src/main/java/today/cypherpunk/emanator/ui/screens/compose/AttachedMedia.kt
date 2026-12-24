package today.cypherpunk.emanator.ui.screens.compose

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.key
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.unit.dp
import today.cypherpunk.emanator.R
import today.cypherpunk.emanator.data.StoredMedia
import today.cypherpunk.emanator.ui.components.MediaThumb
import today.cypherpunk.emanator.ui.components.SlugButton
import today.cypherpunk.emanator.ui.components.SlugTone
import today.cypherpunk.emanator.ui.theme.LocalConsole
import today.cypherpunk.emanator.ui.theme.Type

/**
 * The pictures and videos linked in the text (web: media_preview_controller):
 * a preview, a description for people who cannot see it, which media servers
 * have the file, and a way to take it out of the text.
 */
@Composable
fun AttachedMedia(
    urls: List<String>,
    media: DraftMedia,
    enabled: Boolean,
    onDescribe: (url: String, text: String) -> Unit,
    onRemove: (url: String) -> Unit,
) {
    val c = LocalConsole.current
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        urls.forEach { url ->
            key(url) {
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    MediaThumb(url, media.alts[url], Modifier.padding(top = 8.dp), videoFrame = true)
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        OutlinedTextField(
                            value = media.alts[url].orEmpty(),
                            onValueChange = { onDescribe(url, it.take(MAX_DESCRIPTION)) },
                            label = { Text(stringResource(R.string.media_alt_label)) },
                            placeholder = { Text(stringResource(R.string.media_alt_placeholder), style = Type.bodyDense, color = c.muted) },
                            textStyle = Type.bodyDense.copy(color = c.text),
                            maxLines = 4,
                            enabled = enabled,
                            modifier = Modifier.fillMaxWidth(),
                        )
                        media.uploads[url]?.let { StoredOn(it) }
                        SlugButton(
                            stringResource(R.string.media_remove), { onRemove(url) },
                            Modifier.align(Alignment.End), tone = SlugTone.Short, enabled = enabled,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun StoredOn(stored: StoredMedia) {
    val c = LocalConsole.current
    if (stored.servers.isNotEmpty()) {
        Text(stringResource(R.string.media_stored_on, stored.servers.joinToString(", ")), style = Type.small, color = c.muted)
    }
    if (stored.skippedServers.isNotEmpty()) {
        Text(stringResource(R.string.media_not_on, stored.skippedServers.joinToString(", ")), style = Type.small, color = c.muted)
    }
    if (stored.metadataRemoved == false) {
        Text(stringResource(R.string.media_metadata_kept), style = Type.small, color = c.redText)
    }
}

/** BlossomUpload::MAX_ALT_LENGTH on the server. */
private const val MAX_DESCRIPTION = 1000
