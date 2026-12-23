package com.favlib.tv.sites

import android.content.Context
import android.graphics.drawable.BitmapDrawable
import coil.imageLoader
import coil.request.CachePolicy
import coil.request.ImageRequest
import coil.request.SuccessResult
import com.favlib.tv.data.DataJson
import com.favlib.tv.data.JsonFile
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import java.io.File

/**
 * A 64-bit fingerprint of a cover (difference hash: which of two neighbouring spots is brighter, on a 9×8 grid). The same
 * picture at another size or quality gives nearly the same bits. Made only for results that may be the same video
 * ([HitRules.doubtful]) and kept, so a cover is read once.
 */
object PicHash {
    private const val MAX = 5_000
    /** Marks a picture that could not be used (too flat, or did not load). */
    private const val NONE = 0L
    private val mem = object : LinkedHashMap<String, Long>(256, 0.75f, true) {
        override fun removeEldestEntry(e: MutableMap.MutableEntry<String, Long>?) = size > MAX
    }
    private var app: Context? = null
    private var file: JsonFile<Map<String, Long>>? = null

    @Synchronized internal fun init(ctx: Context) {
        if (file != null) return
        app = ctx.applicationContext
        file = JsonFile(File(ctx.applicationContext.filesDir, "pichash.json"), MapSerializer(String.serializer(), Long.serializer()))
        file?.read()?.let { mem.putAll(it) }
    }

    @Synchronized fun get(url: String): Long? = mem[key(url)]?.takeIf { it != NONE }
    @Synchronized private fun known(url: String) = key(url) in mem
    @Synchronized private fun put(url: String, h: Long) { mem[key(url)] = h }
    private fun key(url: String) = Integer.toHexString(url.hashCode()) + Integer.toHexString(url.reversed().hashCode())

    /** [gray]: 72 brightness values, 8 rows of 9. */
    fun of(gray: IntArray): Long {
        var h = 0L
        for (y in 0 until 8) for (x in 0 until 8) h = (h shl 1) or (if (gray[y * 9 + x] > gray[y * 9 + x + 1]) 1L else 0L)
        // nearly all one way: a flat or empty picture looks like every other one
        return if (java.lang.Long.bitCount(h) in 8..56) h else NONE
    }
    fun distance(a: Long, b: Long) = java.lang.Long.bitCount(a xor b)

    /** Reads the covers not known yet, one after the other. true = something new was learned. */
    suspend fun fill(urls: Collection<String>): Boolean {
        val ctx = app ?: return false
        var added = false
        val until = android.os.SystemClock.elapsedRealtime() + 30_000   // the rest at the next look
        for (u in urls) {
            if (known(u)) continue
            if (android.os.SystemClock.elapsedRealtime() > until) break
            put(u, withTimeoutOrNull(5_000) { try { read(ctx, u) } catch (e: CancellationException) { throw e } catch (e: Exception) { null } ?: NONE } ?: continue)
            added = true
        }
        if (added) runCatching { file?.write(synchronized(this) { HashMap(mem) }) }
        return added
    }

    private suspend fun read(ctx: Context, url: String): Long? {
        val req = ImageRequest.Builder(ctx).data(url).size(36, 32).allowHardware(false).memoryCachePolicy(CachePolicy.DISABLED).build()
        val b = ((ctx.imageLoader.execute(req) as? SuccessResult)?.drawable as? BitmapDrawable)?.bitmap ?: return null
        val s = android.graphics.Bitmap.createScaledBitmap(b, 9, 8, true)
        val px = IntArray(72)
        s.getPixels(px, 0, 9, 0, 0, 9, 8)
        return of(IntArray(72) { i -> val c = px[i]; ((c shr 16 and 255) * 299 + (c shr 8 and 255) * 587 + (c and 255) * 114) / 1000 })
    }
}
