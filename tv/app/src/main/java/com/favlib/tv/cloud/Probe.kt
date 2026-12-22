package com.favlib.tv.cloud

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Color
import android.media.MediaDataSource
import android.media.MediaMetadataRetriever
import coil.imageLoader
import coil.request.ImageRequest
import androidx.core.graphics.drawable.toBitmap
import com.favlib.tv.data.Graph
import java.io.IOException

/** One small read window. Avoid downloading a multi-GB video just to inspect metadata. */
internal class Probe(private val sid: String, private val f: CloudFile, private val paused: () -> Boolean = { false }) : MediaDataSource() {
    private val bytes = ByteArray(256 * 1024)
    private var base = -1L
    private var length = 0
    private var budget = 16
    var quotaSeconds = 0L
        private set
    override fun getSize() = f.size
    override fun close() { budget = 0 }
    override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
        if (size == 0) return 0
        if (position < 0 || position >= f.size) return -1
        if (base < 0 || position !in base until base+length) {
            if (paused() || --budget < 0) throw IOException()
            base = position
            length = 0
            val want = minOf(bytes.size.toLong(), f.size-position).toInt()
            try {
                MegaClient.stream(sid,f,position,position+want-1).use { input ->
                    while (length < want) {
                        val n = input.read(bytes,length,want-length)
                        if (n <= 0) break
                        length += n
                    }
                }
            } catch (e: TransferLimit) {
                quotaSeconds = e.seconds
                budget = 0
                throw IOException()
            } catch (_: Exception) { throw IOException() }
        }
        val from = (position-base).toInt()
        val n = minOf(size,length-from)
        if (n <= 0) return -1
        bytes.copyInto(buffer,offset,from,from+n)
        return n
    }
    /** Reads the first and last 64 KB only. "-" = the file is too small to have one; throws when it can't be read now. */
    fun oshash(): String {
        if (f.size < 131072) return "-"
        fun part(from: Long): ByteArray {
            if (paused()) throw IOException()
            val out = ByteArray(65536)
            try { MegaClient.stream(sid,f,from,from+65535).use { java.io.DataInputStream(it).readFully(out) } }
            catch (e: TransferLimit) { quotaSeconds = e.seconds; throw IOException() }
            return out
        }
        return oshash(f.size,part(0),part(f.size-65536))
    }
    fun preview(): Bitmap? {
        val r = MediaMetadataRetriever()
        return try {
            r.setDataSource(this)
            val ms = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: return null
            r.getScaledFrameAtTime(ms*400,MediaMetadataRetriever.OPTION_CLOSEST_SYNC,320,180)
        } finally { r.release(); close() }
    }
    fun inspect(extra: Boolean = false): CloudFile {
        val r = MediaMetadataRetriever()
        return try {
            r.setDataSource(this)
            val ms = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: return f
            if (ms <= 0) return f
            val name = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_TITLE).orEmpty().take(160)
            val height = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
            val points = if (extra) listOf(5,18,35,55,76,93) else listOf(25,65,10,45,85)
            val samples = points.mapNotNull { percent ->
                runCatching {
                    val b = r.getScaledFrameAtTime(ms*10*percent,MediaMetadataRetriever.OPTION_CLOSEST_SYNC,90,80)
                    b?.let { try { describe(it) } finally { it.recycle() } }
                }.getOrNull()
            }
            f.copy(seconds=(ms/1000).toInt(),height=height,title=name,frames=(f.frames+samples.map { it.edges }).distinct(),
                samples=(f.samples+samples).distinct(),checked=true,detailed=extra)
        } finally { r.release(); close() }
    }

    companion object {
        /** One MediaMetadataRetriever (and its decoder) at a time in the whole app: the scan and a preview. */
        val lock = kotlinx.coroutines.sync.Mutex()
        fun signature(bitmap: Bitmap): Long? {
            val b = Bitmap.createScaledBitmap(bitmap,9,8,true)
            fun lum(x: Int,y: Int): Int {
                val c = b.getPixel(x,y)
                return Color.red(c)*3+Color.green(c)*6+Color.blue(c)
            }
            var bits = 0L
            try {
                for (y in 0..7) for (x in 0..7) bits = (bits shl 1) or if (lum(x,y)>lum(x+1,y)) 1L else 0L
            } finally { if (b !== bitmap) b.recycle() }
            return bits.takeIf { it.countOneBits() in 10..54 }
        }
        fun describe(bitmap:Bitmap): Look? {
            val hash=signature(bitmap) ?: return null
            val grid=Bitmap.createScaledBitmap(bitmap,4,3,true)
            val colors=List(12) { grid.getPixel(it%4,it/4) and 0xffffff }
            if (grid!==bitmap) grid.recycle()
            return Look(hash,colors)
        }
        suspend fun poster(context: Context, ref: String): Look? {
            val data = Graph.photos.model(ref) ?: return null
            // Read the shared cache but never fill it: hundreds of tiny scan copies would push the posters out.
            val req = ImageRequest.Builder(context).data(data).size(90,80).allowHardware(false)
                .memoryCachePolicy(coil.request.CachePolicy.READ_ONLY).build()
            return context.imageLoader.execute(req).drawable?.toBitmap(90,80)?.let { describe(it) }
        }
    }
}
