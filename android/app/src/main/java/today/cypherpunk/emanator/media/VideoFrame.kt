package today.cypherpunk.emanator.media

import android.media.MediaMetadataRetriever
import android.os.Build
import coil3.ImageLoader
import coil3.asImage
import coil3.decode.DataSource
import coil3.fetch.FetchResult
import coil3.fetch.Fetcher
import coil3.fetch.ImageFetchResult
import coil3.key.Keyer
import coil3.request.Options
import kotlinx.coroutines.runInterruptible
import java.io.IOException

/**
 * The first frame of a video on a media server, as something Coil can load.
 * The platform reads only the parts of the file it needs.
 */
data class VideoFrame(val url: String)

class VideoFrameFetcher(private val frame: VideoFrame) : Fetcher {
    override suspend fun fetch(): FetchResult = runInterruptible {
        val retriever = MediaMetadataRetriever()
        try {
            retriever.setDataSource(frame.url, emptyMap())
            val option = MediaMetadataRetriever.OPTION_CLOSEST_SYNC
            val bitmap = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                retriever.getScaledFrameAtTime(0, option, MAX_EDGE, MAX_EDGE)
            } else {
                retriever.getFrameAtTime(0, option)
            } ?: throw IOException("no frame")
            ImageFetchResult(bitmap.asImage(), isSampled = true, dataSource = DataSource.NETWORK)
        } catch (e: RuntimeException) {
            throw IOException(e)
        } finally {
            retriever.release()
        }
    }

    class Factory : Fetcher.Factory<VideoFrame> {
        override fun create(data: VideoFrame, options: Options, imageLoader: ImageLoader) = VideoFrameFetcher(data)
    }

    class Key : Keyer<VideoFrame> {
        override fun key(data: VideoFrame, options: Options) = "frame:${data.url}"
    }

    private companion object {
        const val MAX_EDGE = 640
    }
}
