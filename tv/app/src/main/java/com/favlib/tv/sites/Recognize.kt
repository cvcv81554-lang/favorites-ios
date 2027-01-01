package com.favlib.tv.sites

import android.graphics.Bitmap
import android.media.MediaDataSource
import android.media.MediaMetadataRetriever
import android.os.Build
import android.os.SystemClock
import android.util.Log
import com.favlib.tv.cloud.Cloud
import com.favlib.tv.cloud.Probe
import com.favlib.tv.data.DemoLaunch
import com.favlib.tv.data.Graph
import com.favlib.tv.diag.DiagMonitor
import com.favlib.tv.discover.DiscoverKeys
import com.favlib.tv.player.HeroPlayback
import com.favlib.tv.watch.isMinorBirth
import com.favlib.tv.watch.normTitle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.Response
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.TimeUnit

/**
 * «وش هذا الفيديو؟»: 25 pictures of a site video → its fingerprint ([PictureHash]) → the StashDB scene that has it.
 * Experimental and bounded: one at a time in the app, never beside a video, at most [MAX_BYTES] and [MAX_MS]. Only the
 * fingerprint goes to StashDB, in the body of a request with his own key. A failure changes nothing; a sure answer is
 * written as the cast of the video's page ([SiteFacts]), which the «هي ولا لا» rules then read.
 */
internal object Recognize {
    private const val MAX_BYTES = 48L * 1024 * 1024
    private const val MAX_MS = 120_000L
    private const val PER_DAY = 10

    sealed class Answer {
        /** [hers]: his performers in it, by library id. */
        class Found(val match: PictureMatch, val hers: List<String>) : Answer()
        object Unknown : Answer()
        class Failed(val why: String) : Answer()
    }

    val ready: Boolean get() = DiscoverKeys.stashKey().isNotEmpty()

    private val answers = object : LinkedHashMap<String, Answer>(16, 0.75f, true) {
        override fun removeEldestEntry(e: MutableMap.MutableEntry<String, Answer>?) = size > 60
    }

    /** [step]: pictures read so far, from a worker thread. [media]: a link already known, used when the page gives none. */
    suspend fun ask(page: String, media: SiteMedia? = null, who: List<String> = emptyList(), quiet: Boolean = false, step: (Int) -> Unit = {}): Answer {
        synchronized(answers) { answers[page] }?.let { return it }
        if (!ready && !DemoLaunch.active) return Answer.Failed("يحتاج مفتاح StashDB. أضفه من الجوال وزامن")
        return try {
            val a = withContext(Dispatchers.IO) { find(page, media, who, quiet, step) }
            if (a !is Answer.Failed) synchronized(answers) { answers[page] = a }
            a
        } catch (e: CancellationException) { throw e } catch (e: Exception) {
            Log.i("FavSites", "recognise failed host=${Capture.host(page)} cause=${e.javaClass.simpleName}")
            Answer.Failed("ما قدرت أقرأ الفيديو")
        } catch (e: OutOfMemoryError) { Answer.Failed("الذاكرة ما تكفي الحين") }
    }

    private suspend fun find(page: String, media: SiteMedia?, who: List<String>, quiet: Boolean, step: (Int) -> Unit): Answer {
        // a small copy is enough (the pictures are 160 wide) and is read several times faster
        val m = (if (Extract.supports(page)) Extract.quick(page, small = true).media else null) ?: media ?: return Answer.Failed("ما لقيت رابط الفيديو")
        val (hash, sec) = Probe.lock.withLock {
            withContext(Dispatchers.Main) { HeroPlayback.releaseAll() }
            withTimeoutOrNull(MAX_MS + 10_000) { runInterruptible(Dispatchers.IO) { Frames(m, quiet, step).print() } }
        } ?: return Answer.Failed("ما قدرت أقرأ صور الفيديو")
        if (DemoLaunch.active) Log.i("FavSites", "recognise print=${PictureHash.text(hash)} sec=$sec")
        if (!ready) return Answer.Unknown
        val scenes = Stash.byPrint(hash) ?: return Answer.Failed("ما قدرت أوصل StashDB")
        var best = PictureMatch.best(hash, sec, scenes)
        // StashDB looks for nearly equal prints only: her own scenes are compared here, with more tolerance
        if (best?.sure != true) for (p in library(who).take(2)) {
            val own = PictureMatch.best(hash, sec, Stash.of(p.stashId, sec))
            if (own != null && (best == null || own.sure || own.distance < best.distance)) best = own
            if (best?.sure == true) break
        }
        val b = best ?: return Answer.Unknown
        val hers = b.named.mapNotNull { p -> mine(p)?.id }.distinct()
        if (b.sure) {
            settle(page, b)
            SiteNews.recognised(page, b.scene.id, b.scene.title, b.scene.date, b.scene.sec)
        }
        return Answer.Found(b, hers)
    }

    private fun library(ids: List<String>) = ids.mapNotNull { id -> runCatching { Graph.library.performer(id) }.getOrNull() }
        .filter { it.stashId.isNotBlank() && !isMinorBirth(it.birth) }

    private fun mine(p: StashScene.Person) = Graph.library.snapshot.value.performers.firstOrNull {
        !isMinorBirth(it.birth) && (if (it.stashId.isNotBlank()) it.stashId == p.id else normTitle(it.name) == normTitle(p.name))
    }

    private fun settle(page: String, m: PictureMatch) {
        // her library name too, when StashDB knows her by another one
        val cast = m.named.flatMap { listOfNotNull(it.name, it.credited.ifBlank { null }, mine(it)?.name) }.distinct().take(12)
        if (cast.isEmpty()) return
        SiteFacts.put(page, (SiteFacts.get(page) ?: SiteFact()).copy(cast = cast, at = System.currentTimeMillis()))
        SiteFacts.save()
    }

    // ── when the TV is left alone ──

    private val tried = LinkedHashSet<String>()
    private var day = 0L
    private var today = 0

    /** One not proven video, when everything else is prepared ([SitePrep] calls it and cancels it on a button). false = none. */
    suspend fun idle(): Boolean {
        if (!ready || !DiagMonitor.foreground || DiagMonitor.tooFullForWebView()) return false
        val d = System.currentTimeMillis() / 86_400_000L
        if (d != day) { day = d; today = 0 }
        if (today >= PER_DAY) return false
        // a new upload first: is it a new work, or an old one put up again?
        val new = SiteNews.unnamed().firstOrNull { it.page !in tried }
        val page = new?.page ?: SitePlay.unproven().firstOrNull { it.page !in tried && SiteFacts.get(it.page)?.cast.isNullOrEmpty() }?.page ?: return false
        ask(page, who = new?.who ?: SitePlay.who(page), quiet = true)
        // reached only when it wasn't cut off by a button
        tried.add(page)
        today++
        return true
    }

    // ── frames ──

    /** One picture of a copy for «كل المصادر», its real height (0 = not known) and the size of the file (0 = not known). */
    class Shot(val image: Bitmap?, val height: Int, val bytes: Long)

    /** A third into the video, small. One at a time (the caller's part), never beside a video. null = no link or no picture. */
    suspend fun shot(page: String): Shot? {
        if (DiagMonitor.tooFullForWebView()) return null
        val m = Extract.quick(page, 10_000).media ?: return null
        return Probe.lock.withLock {
            withContext(Dispatchers.Main) { HeroPlayback.releaseAll() }
            withTimeoutOrNull(25_000) {
                runInterruptible(Dispatchers.IO) {
                    try { Frames(m, true) {}.shot() } catch (e: IOException) { null } catch (e: RuntimeException) { null } catch (e: OutOfMemoryError) { null }
                }
            }
        }
    }

    /** Reads the pictures of one video. Blocking; an interrupt ends it at the next read. */
    private class Frames(private val m: SiteMedia, private val quiet: Boolean, private val step: (Int) -> Unit) {
        private val until = SystemClock.elapsedRealtime() + MAX_MS
        private val http = m.client().newBuilder().callTimeout(MAX_MS, TimeUnit.MILLISECONDS).readTimeout(15, TimeUnit.SECONDS).build()
        private var bytes = 0L

        fun spent(n: Int) {
            bytes += n
            // the reads come on Android's threads, which a cancelled job doesn't interrupt
            if (quiet && Cloud.playback.value) throw IOException("a video started")
            if (bytes > MAX_BYTES || SystemClock.elapsedRealtime() > until || Thread.currentThread().isInterrupted) throw IOException("budget")
        }
        fun open(url: String, range: String? = null): Response {
            val b = Request.Builder().url(url)
            for ((k, v) in m.headers) b.header(k, v)
            if (range != null) b.header("Range", range)
            return http.newCall(b.build()).execute()
        }

        fun print(): Pair<Long, Int>? = if (m.hls || m.url.substringBefore('?').lowercase().endsWith(".m3u8")) hls() else file()

        fun shot(): Shot {
            if (m.hls || m.url.substringBefore('?').lowercase().endsWith(".m3u8")) {
                var url = m.url
                var text = String(whole(url))
                HlsParts.variant(text, url)?.let { url = it; text = String(whole(url)) }
                val p = HlsParts.read(text, url) ?: return Shot(null, m.quality, 0)
                val init = p.init?.let { whole(it) } ?: ByteArray(0)
                val part = p.at(p.sec * 0.33)
                val r = MediaMetadataRetriever()
                return try {
                    r.setDataSource(Bytes(init + whole(part.url)))
                    Shot(small(r, if (init.isEmpty()) 0 else (p.sec * 330).toLong()), m.quality, 0)
                } finally { runCatching { r.release() } }
            }
            val r = MediaMetadataRetriever()
            val src = NetFile(this, m.url)
            return try {
                r.setDataSource(src)
                val ms = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: 0L
                fun n(k: Int) = r.extractMetadata(k)?.toIntOrNull() ?: 0
                val lines = minOf(n(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH), n(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT))
                Shot(small(r, ms / 3), if (lines > 0) lines else m.quality, src.size)
            } finally { runCatching { r.release() }; src.close() }
        }
        /** A key frame at card size, two bytes a pixel. */
        private fun small(r: MediaMetadataRetriever, ms: Long): Bitmap? {
            spent(0)
            val b = (if (Build.VERSION.SDK_INT >= 27) r.getScaledFrameAtTime(ms * 1000, MediaMetadataRetriever.OPTION_CLOSEST_SYNC, 480, 270)
                else r.getFrameAtTime(ms * 1000, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)?.let { f -> Bitmap.createScaledBitmap(f, 480, 270, true).also { if (it !== f) f.recycle() } }) ?: return null
            val lean = b.copy(Bitmap.Config.RGB_565, false) ?: return b
            b.recycle()
            return lean
        }

        private fun file(): Pair<Long, Int>? {
            val r = MediaMetadataRetriever()
            val src = NetFile(this, m.url)
            try {
                r.setDataSource(src)
                val ms = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: return null
                val h = height(r)
                return sheet(ms, h) { t -> frame(r, t, h) }
            } finally { runCatching { r.release() }; src.close() }
        }

        private fun hls(): Pair<Long, Int>? {
            var url = m.url
            var text = String(whole(url))
            HlsParts.variant(text, url)?.let { url = it; text = String(whole(url)) }
            val p = HlsParts.read(text, url) ?: return null
            val init = p.init?.let { whole(it) } ?: ByteArray(0)
            var h = 0
            return sheet((p.sec * 1000).toLong(), { h }) { t ->
                val part = p.at(t / 1000.0)
                val r = MediaMetadataRetriever()
                try {
                    r.setDataSource(Bytes(init + whole(part.url)))
                    if (h == 0) h = height(r)
                    // a transport stream starts at 0 in each part; a fragmented mp4 keeps the time of the whole video
                    frame(r, if (init.isEmpty()) (t - part.from * 1000).toLong() else t, h)
                } finally { runCatching { r.release() } }
            }
        }

        private fun whole(url: String): ByteArray = open(url).use { x ->
            if (!x.isSuccessful) throw IOException("HTTP ${x.code}")
            val src = x.body!!.source()
            if (src.request(8L * 1024 * 1024)) throw IOException("too big")
            src.readByteArray().also { spent(it.size) }
        }

        private fun height(r: MediaMetadataRetriever): Int {
            fun n(k: Int) = r.extractMetadata(k)?.toIntOrNull() ?: 0
            val w = n(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)
            val h = n(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)
            return if (n(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION) % 180 == 0) PictureHash.frameHeight(w, h) else PictureHash.frameHeight(h, w)
        }

        private fun sheet(ms: Long, h: Int, at: (Long) -> IntArray?) = sheet(ms, { h }, at)
        private fun sheet(ms: Long, h: () -> Int, at: (Long) -> IntArray?): Pair<Long, Int>? {
            if (ms < 60_000) return null
            var s: PictureHash.Sheet? = null
            var missing = 0
            for ((i, t) in PictureHash.times(ms).withIndex()) {
                val rgb = at(t)
                if (rgb == null) { if (++missing > 1) return null } else (s ?: PictureHash.Sheet(h()).also { s = it }).put(i, rgb)
                step(i + 1)
            }
            val done = s ?: return null
            return if (done.flat()) null else PictureHash.of(done) to (ms / 1000).toInt()
        }

        private fun frame(r: MediaMetadataRetriever, ms: Long, h: Int): IntArray? {
            spent(0)
            // the exact frame, as the fingerprints of others were made; the nearest key frame when the decoder can't
            val b = grab(r, ms, h, MediaMetadataRetriever.OPTION_CLOSEST) ?: grab(r, ms, h, MediaMetadataRetriever.OPTION_CLOSEST_SYNC) ?: return null
            val fit = if (b.width == PictureHash.FRAME_W && b.height == h) b else Bitmap.createScaledBitmap(b, PictureHash.FRAME_W, h, true)
            val out = IntArray(PictureHash.FRAME_W * h)
            fit.getPixels(out, 0, PictureHash.FRAME_W, 0, 0, PictureHash.FRAME_W, h)
            if (fit !== b) fit.recycle()
            b.recycle()
            return out
        }
        private fun grab(r: MediaMetadataRetriever, ms: Long, h: Int, how: Int): Bitmap? = try {
            if (Build.VERSION.SDK_INT >= 27) r.getScaledFrameAtTime(ms * 1000, how, PictureHash.FRAME_W, h) else r.getFrameAtTime(ms * 1000, how)
        } catch (e: RuntimeException) { null }
    }

    private class Bytes(private val b: ByteArray) : MediaDataSource() {
        override fun getSize() = b.size.toLong()
        override fun close() {}
        override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
            if (position < 0 || position >= b.size) return -1
            val n = minOf(size.toLong(), b.size - position).toInt()
            b.copyInto(buffer, offset, position.toInt(), position.toInt() + n)
            return n
        }
    }

    /** A video on a server as a file: read on from where it stands, a new request only for a far jump; the last 3 MB kept. */
    private class NetFile(private val f: Frames, private val url: String) : MediaDataSource() {
        private val size: Long
        private var res: Response? = null
        private var input: InputStream? = null
        private var at = 0L
        private val kept = object : LinkedHashMap<Long, ByteArray>(64, 0.75f, true) {
            override fun removeEldestEntry(e: MutableMap.MutableEntry<Long, ByteArray>?) = size > 48
        }
        init { size = go(0) }

        override fun getSize() = size
        override fun close() { val r = res; res = null; input = null; runCatching { r?.close() } }

        /** Opens at [from]; returns the whole length. */
        private fun go(from: Long): Long {
            close()
            val r = f.open(url, "bytes=$from-")
            val total = r.header("Content-Range")?.substringAfterLast('/')?.toLongOrNull()
            if (r.code != 206 || total == null) { r.close(); throw IOException("no ranges") }
            res = r; input = r.body!!.byteStream(); at = from
            return total
        }

        private fun next(): ByteArray {
            val b = ByteArray(minOf(BLOCK.toLong(), size - at).toInt())
            var n = 0
            while (n < b.size) { val k = input!!.read(b, n, b.size - n); if (k < 0) throw IOException("cut off"); n += k }
            kept[at / BLOCK] = b
            at += n
            f.spent(n)
            return b
        }

        override fun readAt(position: Long, buffer: ByteArray, offset: Int, size: Int): Int {
            if (size == 0) return 0
            if (position < 0 || position >= this.size) return -1
            val i = position / BLOCK
            val b = kept[i] ?: run {
                val start = i * BLOCK
                if (input == null || start < at || start - at > SKIP) go(start)
                try { var x = next(); while (at <= start) x = next(); x } catch (e: IOException) { close(); throw e }
            }
            val o = (position - i * BLOCK).toInt()
            val n = minOf(size, b.size - o)
            b.copyInto(buffer, offset, o, o + n)
            return n
        }
        private companion object { const val BLOCK = 64 * 1024; const val SKIP = 512 * 1024L }
    }

    // ── StashDB ──

    internal object Stash {
        private const val FIELDS = "id title release_date duration studio{name} fingerprints{hash algorithm duration} performers{as performer{id name birth_date country}}"
        private val http: OkHttpClient by lazy { com.favlib.tv.watch.AddonClient.http.newBuilder().callTimeout(15, TimeUnit.SECONDS).followRedirects(false).build() }
        private val ID = Regex("[0-9a-fA-F-]{36}")

        /** Scenes with (nearly) this print; null = StashDB didn't answer. */
        suspend fun byPrint(hash: Long): List<StashScene>? {
            fun print() = buildJsonObject { put("hash", PictureHash.text(hash)); put("algorithm", "PHASH") }
            // the current query, then the older one servers had before it
            return post("query(\$f:[[FingerprintQueryInput!]!]!){findScenesBySceneFingerprints(fingerprints:\$f){$FIELDS}}", buildJsonObject { putJsonArray("f") { addJsonArray { add(print()) } } })
                ?: post("query(\$f:[FingerprintQueryInput!]!){findScenesByFullFingerprints(fingerprints:\$f){$FIELDS}}", buildJsonObject { putJsonArray("f") { add(print()) } })
        }

        /** Her scenes about as long as the video, from the newest 200. */
        suspend fun of(id: String, sec: Int): List<StashScene> {
            if (!ID.matches(id)) return emptyList()
            val out = ArrayList<StashScene>()
            for (p in 1..4) {
                val l = post("query(\$id:ID!,\$p:Int!){queryScenes(input:{performers:{value:[\$id],modifier:INCLUDES},page:\$p,per_page:50,sort:DATE,direction:DESC}){scenes{$FIELDS}}}",
                    buildJsonObject { put("id", id); put("p", p) }) ?: break
                out += l.filter { s -> s.sec == 0 || kotlin.math.abs(s.sec - sec) <= maxOf(60, sec / 10) }
                if (l.size < 50) break
            }
            return out
        }

        private suspend fun post(query: String, vars: JsonObject): List<StashScene>? = try {
            runInterruptible(Dispatchers.IO) {
                val body = buildJsonObject { put("query", query); put("variables", vars) }.toString()
                val req = Request.Builder().url("https://stashdb.org/graphql").header("ApiKey", DiscoverKeys.stashKey())
                    .post(body.toRequestBody("application/json".toMediaType())).build()
                http.newCall(req).execute().use { r ->
                    val src = r.body?.source()
                    if (!r.isSuccessful || src == null || src.request(6L * 1024 * 1024)) null else parse(src.readUtf8())
                }
            }
        } catch (e: CancellationException) { throw e } catch (e: Exception) { null }

        /** null = an error instead of an answer. */
        fun parse(raw: String): List<StashScene>? {
            val data = (runCatching { Json.parseToJsonElement(raw) }.getOrNull() as? JsonObject)?.get("data") as? JsonObject ?: return null
            val rows = ArrayList<JsonObject>()
            fun walk(e: JsonElement?) { when (e) { is JsonArray -> e.forEach { walk(it) }; is JsonObject -> if ("fingerprints" in e) rows += e else e.values.forEach { walk(it) }; else -> Unit } }
            walk(data)
            if (rows.isEmpty() && data.values.all { it is JsonNull }) return null
            fun JsonObject.str(k: String) = (get(k) as? JsonPrimitive)?.contentOrNull.orEmpty().trim()
            fun JsonObject.list(k: String) = (get(k) as? JsonArray)?.filterIsInstance<JsonObject>().orEmpty()
            return rows.mapNotNull { s ->
                val prints = s.list("fingerprints").filter { it.str("algorithm") == "PHASH" }
                    .mapNotNull { f -> PictureHash.read(f.str("hash"))?.let { StashScene.Print(it, f.str("duration").toIntOrNull() ?: 0) } }
                if (s.str("id").isEmpty() || prints.isEmpty()) return@mapNotNull null
                StashScene(s.str("id"), s.str("title"), s.str("release_date"), s.str("duration").toIntOrNull() ?: 0,
                    (s["studio"] as? JsonObject)?.str("name").orEmpty(),
                    s.list("performers").mapNotNull { c -> (c["performer"] as? JsonObject)?.let { StashScene.Person(it.str("id"), it.str("name"), c.str("as"), it.str("birth_date"), it.str("country")) } },
                    prints)
            }
        }
    }
}
