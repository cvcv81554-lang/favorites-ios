package com.favlib.tv.sites

import com.favlib.tv.data.Graph
import com.favlib.tv.data.Performer
import com.favlib.tv.ui.sites.SiteFeed
import com.favlib.tv.watch.isMinorBirth
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.Request
import java.io.File

/** What «لمحات» shows and in which order. Pure (GlimpseTest); FavCore `GlimpseRules` is the same. */
object GlimpseRules {
    class Item(val hit: SiteHit, val who: List<String>, val why: String = "")

    /** Whole, in a good picture, proven, with something to show before it is opened. */
    fun fits(h: SiteHit): Boolean = h.sure && HitRules.full(h.durSec, 0) && !HitRules.mix(h.title) && SourceChoice.quality(h).let { it == 0 || it >= 720 } && Peek.has(h)

    /**
     * By his taste, a known good picture and a real clip first; what he already met here never again, no performer twice in a row,
     * and every fifth one from outside his usual (the best of the lower half), so it keeps learning.
     */
    fun order(items: List<Item>, taste: (Item) -> Double, shown: Set<Int>, last: List<String> = emptyList()): List<Item> {
        val l = items.filter { fits(it.hit) && key(it.hit) !in shown }.distinctBy { it.hit.page }
            .map { i -> i to taste(i) + (if (i.hit.clip.isNotEmpty()) 0.35 else 0.0) + (if (SourceChoice.quality(i.hit) >= 1080) 0.15 else 0.0) }
            .sortedByDescending { it.second }.mapTo(ArrayList()) { it.first }
        val out = ArrayList<Item>(l.size)
        var before = last
        while (l.isNotEmpty()) {
            val from = if (out.size % 5 == 4 && l.size >= 6) l.size / 2 else 0
            var at = (from until l.size).firstOrNull { i -> l[i].who.isEmpty() || l[i].who.none { it in before } } ?: (0 until from).firstOrNull { i -> l[i].who.none { it in before } } ?: 0
            if (at >= l.size) at = 0
            val x = l.removeAt(at)
            out += x; before = x.who
        }
        return out
    }
    fun key(h: SiteHit): Int = h.page.hashCode()

    /** [shown] with [h] and its copies, the newest [max]. */
    fun met(shown: List<Int>, h: SiteHit, max: Int = 4_000): List<Int> = ((listOf(h) + h.others).map { key(it) } + shown).distinct().take(max)
}

/** «لمحات»: a full-screen feed of short silent looks at fresh whole videos. */
object Glimpse {
    @Serializable
    internal data class State(/** Pages already shown (hashes), newest first. */ val shown: List<Int> = emptyList())

    private val json = Json { ignoreUnknownKeys = true }
    @Volatile private var state = State()
    private var file: File? = null

    @Synchronized internal fun init(dir: File) {
        if (file != null) return
        val f = File(dir, "site_glimpse.json")
        file = f
        if (f.isFile) runCatching { state = json.decodeFromString(State.serializer(), f.readText()) }
    }
    @Synchronized internal fun export(): String = json.encodeToString(State.serializer(), State(state.shown.take(1_500)))
    @Synchronized internal fun import(s: String) { val o = json.decodeFromString(State.serializer(), s); state = State((state.shown + o.shown).distinct().take(4_000)); save() }
    private fun save() { val f = file ?: return; runCatching { File(f.path + ".tmp").let { t -> t.writeText(json.encodeToString(State.serializer(), state)); if (!t.renameTo(f)) { f.delete(); t.renameTo(f) } } } }
    @Synchronized fun shown(h: SiteHit) { state = State(GlimpseRules.met(state.shown, h)); save() }

    /** Whom to ask next: favourites, the ones not asked in this visit, in a daily order. */
    internal fun people(l: List<Performer>, ignored: Set<String>): List<Performer> {
        val day = System.currentTimeMillis() / (24 * 3600_000L)
        val ok = l.filter { it.name.isNotBlank() && !isMinorBirth(it.birth) && "p:" + it.id !in ignored }
        return ok.filter { it.fav || it.rating >= 4.0 }.ifEmpty { ok }.sortedBy { (it.id + day).hashCode() }
    }

    /**
     * More of them, some performers at a time: his favourites' results (mostly prepared already), what followed channels and the
     * daily look brought. [asked] = performers already asked in this visit. Empty = nothing new there.
     */
    suspend fun more(asked: Set<String>, have: Set<String>, last: List<String>): Pair<List<GlimpseRules.Item>, Set<String>> = withContext(Dispatchers.Default) {
        val lib = Graph.library.snapshot.value
        val marks = SiteMarks.state.value
        val gate = SiteGate(lib.performers)
        val taste = Taste.of(lib, marks, com.favlib.tv.clips.ClipTaste.forWatch(lib))
        val played = marks.played.mapTo(HashSet()) { it.page }
        val out = ArrayList<GlimpseRules.Item>()
        fun add(h: SiteHit, pid: String?) {
            if (h.page in have || h.page in marks.seen || h.page in marks.hidden || h.page in played || h.site.id !in Sites.enabled.value) return
            val who = gate.who(h) ?: return
            val all = (listOfNotNull(pid) + who).distinct()
            if (all.any { "$it|${h.page}" in marks.notHer } || (all.isNotEmpty() && all.all { "p:$it" in marks.ignored })) return
            out += GlimpseRules.Item(h, all, taste.of(h, all, h.tags.map { SiteTags.query(it) }).second.let { if (it.isEmpty()) "" else "تحب «$it»" })
        }
        if (asked.isEmpty()) for (i in SiteNews.state.value.items) if (i.hit.who.all(gate::adult)) i.hit.hit()?.let { add(it, i.hit.who.firstOrNull()) }
        val turn = people(lib.performers, marks.ignored).filter { it.id !in asked }.take(3)
        for (p in turn) {
            val hits = withTimeoutOrNull(25_000) {
                try { SiteFeed.forPerformer(p.name, limit = 80, aliases = p.aliases, first = true) } catch (e: CancellationException) { throw e } catch (e: Exception) { emptyList() }
            }.orEmpty()
            for (h in hits) add(h, p.id)
        }
        val shown = synchronized(this@Glimpse) { state.shown.toHashSet() }
        GlimpseRules.order(out, { taste.of(it.hit, it.who, it.hit.tags.map { t -> SiteTags.query(t) }).first }, shown, last) to asked + turn.map { it.id }
    }

    /** The next look's clip on the disk before he gets there: one file, at most 6 MB. null = too big or it didn't come (then it is streamed). */
    suspend fun preload(h: SiteHit, dir: File): File? =
        if (h.clip.isEmpty() || h.clip.substringBefore('?').endsWith(".m3u8")) null else loading.withLock { load(h, dir) }

    /** He can reach a clip while it is still being brought: two writers of one file would spoil it. */
    private val loading = Mutex()

    private suspend fun load(h: SiteHit, dir: File): File? = withContext(Dispatchers.IO) {
        val f = File(dir, "glimpse-" + Integer.toHexString(h.clip.hashCode()))
        if (f.isFile && f.length() > 0) return@withContext f
        dir.listFiles()?.filter { it.name.startsWith("glimpse-") }?.sortedByDescending { it.lastModified() }?.drop(1)?.forEach { it.delete() }   // the one on screen stays
        val tmp = File(f.path + ".tmp")
        try {
            val req = Request.Builder().url(h.clip).header("User-Agent", Sites.DESKTOP_UA).header("Referer", h.site.base + "/").build()
            Sites.http.newCall(req).execute().use { r ->
                val body = r.body ?: return@withContext null
                if (!r.isSuccessful || body.contentLength() > MAX) return@withContext null
                body.byteStream().use { i -> tmp.outputStream().use { o ->
                    val buf = ByteArray(32 * 1024); var n = 0L
                    while (true) { ensureActive(); val k = i.read(buf); if (k < 0) break; n += k; if (n > MAX) { tmp.delete(); return@withContext null }; o.write(buf, 0, k) }
                } }
            }
            if (tmp.renameTo(f)) f else null
        } catch (e: CancellationException) { tmp.delete(); throw e } catch (e: Exception) { tmp.delete(); null }
    }
    private const val MAX = 6L * 1024 * 1024
}
