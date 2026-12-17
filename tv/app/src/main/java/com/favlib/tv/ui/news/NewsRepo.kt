package com.favlib.tv.ui.news

import android.content.Context
import android.text.Html
import android.util.Xml
import com.favlib.tv.data.Performer
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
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
)

@Serializable
private data class NewsCache(val fetchedAt: Long = 0, val items: List<NewsItem> = emptyList())

data class NewsState(
    val items: List<NewsItem> = emptyList(),
    val fetchedAt: Long = 0,
    val loading: Boolean = false,
    val error: String? = null,
    val cacheRead: Boolean = false,
)

/** Industry RSS (XBIZ + AVN), cached on disk, refreshed at most every 6 hours unless forced. */
object NewsRepo {
    const val TTL_MS = 30L * 60 * 1000
    private val feeds = listOf(
        "XBIZ" to "https://www.xbiz.com/rss/all.xml",
        "AVN" to "https://www.avn.com/feed/articles.rss",
    )
    private val client by lazy {
        OkHttpClient.Builder()
            .connectTimeout(15, TimeUnit.SECONDS)
            .readTimeout(25, TimeUnit.SECONDS)
            .build()
    }
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val mutex = Mutex()
    private val _state = MutableStateFlow(NewsState())
    val state: StateFlow<NewsState> = _state.asStateFlow()

    private fun cacheFile(ctx: Context) = File(ctx.filesDir, "news_cache.json")

    suspend fun load(ctx: Context, force: Boolean = false) = withContext(Dispatchers.IO) {
        mutex.withLock {
            if (!_state.value.cacheRead) {
                val cached = runCatching { json.decodeFromString(NewsCache.serializer(), cacheFile(ctx).readText()) }.getOrNull()
                _state.value = _state.value.copy(
                    items = cached?.items ?: emptyList(), fetchedAt = cached?.fetchedAt ?: 0, cacheRead = true,
                )
            }
            val s = _state.value
            val fresh = System.currentTimeMillis() - s.fetchedAt < TTL_MS
            if (!force && fresh && s.items.isNotEmpty()) return@withLock

            _state.value = s.copy(loading = true, error = null)
            val results = feeds.map { (name, url) -> runCatching { fetch(name, url) } }
            val items = results.flatMap { it.getOrNull() ?: emptyList() }
            if (items.isEmpty()) {
                _state.value = _state.value.copy(loading = false, error = "ما قدرت أجيب الأخبار. تأكد من الإنترنت.")
                return@withLock
            }
            val cutoff = System.currentTimeMillis() - 60L * 86400_000
            val merged = (items + s.items.filter { it.date >= cutoff })
                .distinctBy { it.link }.sortedByDescending { it.date }.take(240)
            val now = System.currentTimeMillis()
            runCatching { cacheFile(ctx).writeText(json.encodeToString(NewsCache.serializer(), NewsCache(now, merged))) }
            val partial = results.any { it.isFailure }
            _state.value = NewsState(
                items = merged, fetchedAt = now, loading = false, cacheRead = true,
                error = if (partial) "مصدر واحد ما رد، المعروض من الثاني" else null,
            )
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
        try {
            var ev = p.eventType
            while (ev != XmlPullParser.END_DOCUMENT) {
                if (ev == XmlPullParser.START_TAG) {
                    when (p.name.lowercase(Locale.US)) {
                        "item", "entry" -> { inItem = true; title = ""; link = ""; date = ""; desc = "" }
                        "title" -> if (inItem) title = p.nextText()
                        "link" -> if (inItem && link.isEmpty()) {
                            val href = p.getAttributeValue(null, "href")
                            link = if (!href.isNullOrEmpty()) href else p.nextText()
                        }
                        "pubdate", "published", "updated", "dc:date" -> if (inItem && date.isEmpty()) date = p.nextText()
                        "description", "summary" -> if (inItem && desc.isEmpty()) desc = p.nextText()
                    }
                } else if (ev == XmlPullParser.END_TAG) {
                    val n = p.name.lowercase(Locale.US)
                    if (inItem && (n == "item" || n == "entry")) {
                        inItem = false
                        if (title.isNotBlank() && link.isNotBlank()) {
                            out += NewsItem(clean(title), link.trim(), parseDate(date.trim()), source, clean(desc).take(500))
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

    /**
     * Performers whose full name (two words or more) appears as whole words in the item.
     * Plain indexOf with boundary checks: fast enough for thousands of names on Dispatchers.Default.
     */
    fun matches(items: List<NewsItem>, performers: List<Performer>): Map<String, List<Performer>> {
        val names = performers.filter { !com.favlib.tv.watch.isMinorBirth(it.birth) }
            .flatMap { p ->
                (listOf(p.name) + p.aliases.split(',', '،', ';'))
                    .map { it.trim().lowercase(Locale.US) }.distinct()
                    .filter { it.length >= 6 && it.contains(' ') }.map { it to p }
            }.groupBy({ it.first }, { it.second })
            .mapNotNull { (name, people) -> people.singleOrNull()?.let { it to name } }
        val out = HashMap<String, List<Performer>>()
        for (item in items) {
            val text = (item.title + " " + item.summary).lowercase(Locale.US)
            val hits = names.filter { (_, n) -> containsWord(text, n) }.map { it.first }.distinctBy { it.id }
            if (hits.isNotEmpty()) out[item.link] = hits
        }
        return out
    }

    private fun containsWord(text: String, word: String): Boolean {
        var i = text.indexOf(word)
        while (i >= 0) {
            val end = i + word.length
            val before = i == 0 || !text[i - 1].isLetterOrDigit()
            val after = end >= text.length || !text[end].isLetterOrDigit()
            if (before && after) return true
            i = text.indexOf(word, i + 1)
        }
        return false
    }
}
