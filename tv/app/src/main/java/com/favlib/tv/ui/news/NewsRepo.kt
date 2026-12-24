package com.favlib.tv.ui.news

import android.content.Context
import android.text.Html
import android.util.Xml
import com.favlib.tv.data.Performer
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.Request
import org.xmlpull.v1.XmlPullParser
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.text.SimpleDateFormat
import java.time.OffsetDateTime
import java.util.Locale
import java.util.concurrent.TimeUnit

@Serializable
data class NewsItem(
    val title: String,
    val link: String,
    val date: Long,          // ms, 0 when unknown
    val source: String,
    val summary: String = "",
    /** The story's own picture, https only. */
    val image: String = "",
)

@Serializable
private data class NewsCache(
    val fetchedAt: Long = 0,
    val items: List<NewsItem> = emptyList(),
    /** performer id ⇒ آخر مرة سألنا Google News عنها (ms). */
    val checked: Map<String, Long> = emptyMap(),
)

@Serializable
private data class NewsRead(val links: List<String> = emptyList())

data class NewsState(
    val items: List<NewsItem> = emptyList(),
    val fetchedAt: Long = 0,
    val loading: Boolean = false,
    val error: String? = null,
    val cacheRead: Boolean = false,
)

/**
 * أخبار المجال: خلاصات XBIZ وAVN الرسمية + بحث Google News العام بأسماء المتابَعات (حتى 8 في المرة، كل وحدة كل 12 ساعة).
 * محفوظة على الجهاز (60 يومًا)، وتتحدّث كل 30 دقيقة كحد أقصى إلا لو طلبها. مصدر متعذّر لا يوقف الباقي.
 */
object NewsRepo {
    const val TTL_MS = 30L * 60 * 1000
    private val feeds = listOf(
        "XBIZ" to "https://www.xbiz.com/rss/all.xml",
        "AVN" to "https://www.avn.com/feed/articles.rss",
    )
    private val client by lazy {
        // shares the app's one connection pool + dispatcher (sockets, TLS sessions, idle threads)
        com.favlib.tv.watch.AddonClient.http.newBuilder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(25, TimeUnit.SECONDS)
            .build()
    }
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val mutex = Mutex()
    private val _state = MutableStateFlow(NewsState())
    val state: StateFlow<NewsState> = _state.asStateFlow()
    private var checked: Map<String, Long> = emptyMap()

    /** روابط الأخبار المقروءة (آخر 800). */
    private val _read = MutableStateFlow<Set<String>>(emptySet())
    val read: StateFlow<Set<String>> = _read.asStateFlow()
    private var readOrder: List<String> = emptyList()
    @Volatile private var readLoaded = false

    private fun cacheFile(ctx: Context) = File(ctx.filesDir, "news_cache.json")
    private fun readFile(ctx: Context) = File(ctx.filesDir, "news_read.json")

    private fun ensureRead(ctx: Context) {
        if (readLoaded) return
        synchronized(this) {
            if (readLoaded) return
            readOrder = runCatching { json.decodeFromString(NewsRead.serializer(), readFile(ctx).readText()).links }.getOrDefault(emptyList())
            _read.value = readOrder.toSet()
            readLoaded = true
        }
    }

    suspend fun markRead(ctx: Context, links: List<String>) = withContext(Dispatchers.IO) {
        ensureRead(ctx)
        synchronized(this@NewsRepo) {
            val have = _read.value
            val add = links.filter { it.isNotEmpty() && it !in have }.distinct()
            if (add.isEmpty()) return@withContext
            readOrder = (readOrder + add).takeLast(800)
            _read.value = readOrder.toSet()
            runCatching { readFile(ctx).writeText(json.encodeToString(NewsRead.serializer(), NewsRead(readOrder))) }
        }
    }

    suspend fun load(ctx: Context, performers: List<Performer> = emptyList(), force: Boolean = false) = withContext(Dispatchers.IO) {
        ensureRead(ctx)
        if (com.favlib.tv.data.DemoLaunch.active) { _state.value = NewsState(com.favlib.tv.data.DemoData.news(), System.currentTimeMillis(), cacheRead = true); return@withContext }
        mutex.withLock {
            if (!_state.value.cacheRead) {
                val cached = runCatching { json.decodeFromString(NewsCache.serializer(), cacheFile(ctx).readText()) }.getOrNull()
                checked = cached?.checked ?: emptyMap()
                _state.value = _state.value.copy(
                    items = cached?.items ?: emptyList(), fetchedAt = cached?.fetchedAt ?: 0, cacheRead = true,
                )
            }
            val s = _state.value
            val fresh = System.currentTimeMillis() - s.fetchedAt < TTL_MS
            if (!force && fresh && s.items.isNotEmpty()) return@withLock

            _state.value = s.copy(loading = true, error = null)
            try {
            val now = System.currentTimeMillis()
            val targets = NewsRules.googleTargets(performers, checked, now)
            val (feedResults, googleResults) = coroutineScope {
                val f = feeds.map { (name, url) -> async { name to runCatching { fetch(name, url) } } }
                val g = targets.map { p ->
                    async { p.id to runCatching { NewsRules.cleanGoogleNews(fetch("Google News", NewsRules.googleNewsUrl(p)!!)) } }
                }
                f.awaitAll() to g.awaitAll()
            }
            val newChecked = checked.toMutableMap()
            for ((id, r) in googleResults) if (r.isSuccess) newChecked[id] = now
            checked = newChecked.filterValues { now - it < 30L * 86400_000 }
            val items = (feedResults.flatMap { it.second.getOrNull() ?: emptyList() } +
                googleResults.flatMap { it.second.getOrNull() ?: emptyList() })
                .filterNot { NewsRules.hasKana(it.title) }
            val failed = feedResults.filter { it.second.isFailure }.map { it.first } +
                (if (googleResults.isNotEmpty() && googleResults.none { it.second.isSuccess }) listOf("Google News") else emptyList())
            if (items.isEmpty() && s.items.isEmpty()) {
                _state.value = _state.value.copy(loading = false, error = "ما قدرت أجيب الأخبار. تأكد من الإنترنت.")
                return@withLock
            }
            val cutoff = now - 60L * 86400_000
            val merged = (items + s.items).filter { it.date == 0L || it.date >= cutoff }
                .distinctBy { it.link }.sortedByDescending { it.date }.take(400)
            runCatching { cacheFile(ctx).writeText(json.encodeToString(NewsCache.serializer(), NewsCache(now, merged, checked))) }
            _state.value = NewsState(
                items = merged, fetchedAt = if (items.isEmpty()) s.fetchedAt else now, loading = false, cacheRead = true,
                error = if (failed.isEmpty()) null else "\u200F" + failed.joinToString(" و ") + " ما رد، نعيد المحاولة تلقائيًا",
            )
            } finally {
                // screen left in the middle of a refresh: «يحدّث…» stayed on and «حدّث» stayed disabled
                if (_state.value.loading) _state.value = _state.value.copy(loading = false)
            }
        }
    }

    private fun fetch(source: String, url: String): List<NewsItem> {
        val req = Request.Builder().url(url).header("User-Agent", "FavoritesTV/1.0 (Android TV)").build()
        return client.newCall(req).execute().use { resp ->
            if (!resp.isSuccessful) throw IOException("HTTP ${resp.code}")
            val body = resp.body ?: throw IOException("empty body")
            body.byteStream().use { parse(it, source) }
        }
    }

    /** RSS 2.0 <item> and Atom <entry>. Stops quietly at malformed markup and keeps what it read. */
    private fun parse(stream: InputStream, source: String): List<NewsItem> {
        val out = ArrayList<NewsItem>()
        val p = Xml.newPullParser()
        p.setFeature(XmlPullParser.FEATURE_PROCESS_NAMESPACES, false)
        p.setInput(stream, null)
        var inItem = false
        var title = ""
        var link = ""
        var date = ""
        var desc = ""
        var image = ""
        try {
            var ev = p.eventType
            while (ev != XmlPullParser.END_DOCUMENT) {
                if (ev == XmlPullParser.START_TAG) {
                    when (p.name.lowercase(Locale.US)) {
                        "item", "entry" -> { inItem = true; title = ""; link = ""; date = ""; desc = ""; image = "" }
                        "title" -> if (inItem) title = p.nextText()
                        "link" -> if (inItem && link.isEmpty()) {
                            val href = p.getAttributeValue(null, "href")
                            link = if (!href.isNullOrEmpty()) href else p.nextText()
                        }
                        "pubdate", "published", "updated", "dc:date" -> if (inItem && date.isEmpty()) date = p.nextText()
                        "media:content", "media:thumbnail", "enclosure" -> if (inItem && image.isEmpty() && NewsRules.isPicture(p.getAttributeValue(null, "url"), p.getAttributeValue(null, "type") ?: p.getAttributeValue(null, "medium")))
                            image = p.getAttributeValue(null, "url")
                        "description", "summary" -> if (inItem && desc.isEmpty()) desc = p.nextText()
                    }
                } else if (ev == XmlPullParser.END_TAG) {
                    val n = p.name.lowercase(Locale.US)
                    if (inItem && (n == "item" || n == "entry")) {
                        inItem = false
                        if (title.isNotBlank() && link.isNotBlank()) {
                            out += NewsItem(clean(title), link.trim(), parseDate(date.trim()), source, clean(desc).take(500), image.ifEmpty { NewsRules.firstPicture(desc) })
                        }
                    }
                }
                ev = p.next()
            }
        } catch (_: Exception) {
            // Keep the items parsed so far.
        }
        return out
    }

    private fun clean(s: String): String {
        if (s.isBlank()) return ""
        val text = Html.fromHtml(s, Html.FROM_HTML_MODE_LEGACY).toString()
        return text.replace('￼', ' ').replace(Regex("\\s+"), " ").trim()
    }

    private val rfcPatterns = listOf("EEE, dd MMM yyyy HH:mm:ss Z", "EEE, d MMM yyyy HH:mm:ss Z", "EEE, dd MMM yyyy HH:mm:ss zzz", "EEE, dd MMM yyyy HH:mm Z")

    private fun parseDate(s: String): Long {
        if (s.isEmpty()) return 0
        for (pattern in rfcPatterns) {
            val t = runCatching { SimpleDateFormat(pattern, Locale.US).parse(s)?.time }.getOrNull()
            if (t != null) return t
        }
        return runCatching { OffsetDateTime.parse(s).toInstant().toEpochMilli() }.getOrDefault(0)
    }
}
