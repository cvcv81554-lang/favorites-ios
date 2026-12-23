package com.favlib.tv.sites

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import kotlinx.serialization.json.Json
import java.io.File

/** What a video's own page said: best height it offers, seconds, cast. 0 / empty = the page doesn't say. */
@Serializable
data class SiteFact(val h: Int = 0, val d: Int = 0, val cast: List<String> = emptyList(), val at: Long = 0,
                    /** Known tags ([SiteTags]) and the channel or studio it belongs to ([Channels]). */
                    val tags: List<String> = emptyList(), val chan: String = "", val chanName: String = "",
                    /** 1 = read by the version that looks for tags and the channel. */ val v: Int = 0)

/** Facts of single video pages, kept 45 days (they don't change): memory + one small file. */
object SiteFacts {
    private const val TTL = 45 * 24 * 3600_000L
    private const val MAX = 6_000
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = false }
    private val ser = MapSerializer(String.serializer(), SiteFact.serializer())
    private val mem = object : LinkedHashMap<String, SiteFact>(256, 0.75f, true) {
        override fun removeEldestEntry(e: MutableMap.MutableEntry<String, SiteFact>?) = size > MAX
    }
    private var file: File? = null
    private var dirty = 0

    @Synchronized internal fun init(dir: File) {
        if (file != null) return
        val f = File(dir, "sitefacts.json")
        file = f
        if (f.isFile) runCatching { mem.putAll(json.decodeFromString(ser, f.readText())) }.onFailure { f.delete() }
    }

    @Synchronized fun get(page: String): SiteFact? = mem[page]?.takeIf { System.currentTimeMillis() - it.at < TTL }

    @Synchronized fun put(page: String, f: SiteFact) {
        mem[page] = f
        if (++dirty >= 25) save()
    }

    @Synchronized fun save() {
        val f = file ?: return
        if (dirty == 0) return
        dirty = 0
        runCatching {
            val tmp = File(f.path + ".tmp")
            tmp.writeText(json.encodeToString(ser, mem))
            if (!tmp.renameTo(f)) { f.delete(); tmp.renameTo(f) }
        }
    }

    /** What really played, more reliable than any page. */
    fun played(page: String, height: Int, sec: Int) {
        val o = get(page) ?: SiteFact()
        put(page, o.copy(h = if (height > 0) height else o.h, d = if (sec > 60) sec else o.d, at = System.currentTimeMillis()))
    }

    /** Reads one video page. null = could not be read now. Nothing is thrown but a cancellation. */
    suspend fun read(h: SiteHit): SiteFact? = open(h).fact

    /** What opening a video's page gave. [fact] null = could not be read now (the network, a block); [gone] = the site says it is not there any more. */
    class Page(val fact: SiteFact? = null, val gone: Boolean = false, val html: String = "", val url: String = "")

    /** The page itself as well: for its related videos ([Similar]) and to know whether it is still there ([Rescue]). */
    suspend fun open(h: SiteHit): Page = withContext(Dispatchers.IO) {
        try {
            val page = Extract.watchPage(h.page)
            val res = Sites.fetchRaw(page, referer = h.site.base.ifEmpty { null }, maxBytes = 2L * 1024 * 1024)
            Sites.checkCode(res)
            if (res.code == 404 || res.code == 410) return@withContext Page(SiteFact(at = System.currentTimeMillis(), d = -1).also { put(h.page, it) }, gone = true)
            if (res.code !in 200..299) return@withContext Page()
            val at = res.url.ifEmpty { page }
            val best = try { Extract.candidates(h.site, at, res.body).maxOfOrNull { it.quality } ?: -1 }
                catch (e: CancellationException) { throw e } catch (e: Exception) { -1 }
            if (best < 0 && RescueRules.removed(page, at, res.body)) return@withContext Page(gone = true, url = at)
            val chan = Channels.read(res.body, at) { host -> Sites.byHost(host)?.id == h.site.id }
            val f = SiteFact(best.coerceAtLeast(0), HitRules.pageSeconds(res.body), HitRules.cast(res.body), System.currentTimeMillis(),
                SiteTags.of("", SiteTags.read(res.body)), chan?.url.orEmpty(), chan?.title.orEmpty(), 1)
            put(h.page, f)
            Page(f, false, res.body, at)
        } catch (e: CancellationException) { throw e } catch (e: Exception) { Page() }
    }
}
