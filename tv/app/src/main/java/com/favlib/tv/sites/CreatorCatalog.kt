package com.favlib.tv.sites

import com.favlib.tv.clips.ClipFeed
import com.favlib.tv.data.*
import com.favlib.tv.discover.DiscoverKeys
import com.favlib.tv.watch.PerformerMatcher
import com.favlib.tv.watch.isMinorBirth
import kotlinx.coroutines.*
import kotlinx.serialization.json.*
import okhttp3.*
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import java.net.URLEncoder
import java.time.LocalDate
import java.util.concurrent.TimeUnit

/** Official links are for navigation only. No account cookies, stream extraction or sync of the links. */
internal object CreatorCatalog {
    val hosts = mapOf("onlyfans.com" to "OnlyFans", "fansly.com" to "Fansly", "manyvids.com" to "ManyVids",
        "loyalfans.com" to "LoyalFans", "fanvue.com" to "Fanvue", "adultempire.com" to "AdultEmpire",
        "adultdvdempire.com" to "AdultEmpire")
    data class Card(val platform: String, val title: String, val date: String = "", val link: String = "",
                    val work: String = "", val clip: String = "", val profile: Boolean = false)
    data class Result(val items: List<Card>, val info: String)
    // shares the app's connection pool and dispatcher (no extra pool / threads on the 2 GB TV)
    private val api by lazy {
        com.favlib.tv.watch.AddonClient.http.newBuilder().followRedirects(false).followSslRedirects(false)
            .callTimeout(12, TimeUnit.SECONDS).build()
    }
    private val printable = Regex("[A-Za-z0-9_./~%-]+")
    fun official(raw: String): Pair<String,String>? {
        val u = raw.toHttpUrlOrNull() ?: return null
        val host = u.host.removePrefix("www.")
        val name = hosts[host] ?: return null
        if (!u.isHttps || u.port != 443 || u.username.isNotEmpty() || u.password.isNotEmpty() ||
            u.encodedPath.length !in 2..400 || !printable.matches(u.encodedPath) ||
            u.pathSegments.firstOrNull()?.lowercase() in setOf("login","search","redirect","out","auth","register")) return null
        return name to u.newBuilder().query(null).fragment(null).build().toString()
    }
    fun eligible(p: Performer, day: LocalDate = LocalDate.now()) =
        p.id.isNotBlank() && p.name.isNotBlank() && !p.country.equals("JP", true) && !Match.isExcluded(p.name) &&
            !isMinorBirth(p.birth, day)

    fun local(p: Performer, lib: LibrarySnapshot, clips: List<Clip>, today: LocalDate): List<Card> {
        if (!eligible(p,today)) return emptyList()
        val byId = lib.performers.associateBy { it.id }
        val rows = ArrayList<Card>()
        for (w in lib.works) {
            if (p.id !in w.who || w.upc || Match.isExcluded(w.t)) continue
            val day = ClipFeed.parseDate(w.date) ?: continue
            if (day > today || !w.who.all { id -> byId[id]?.let { eligible(it,day) } == true }) continue
            val platform = official(w.u)?.first ?: hosts.values.firstOrNull { it.equals(w.s.trim(), true) } ?: continue
            rows += Card(platform, w.t, w.date, work = w.key)
        }
        for (c in clips) {
            val platform = hosts.values.firstOrNull { it.equals(c.src.trim(),true) } ?: continue
            if (p.id !in c.who || !ClipFeed.allowed(c,byId,today) || Match.isExcluded(c.title)) continue
            val day = ClipFeed.parseDate(c.date) ?: continue
            if (day > today || !c.who.all { id -> byId[id]?.let { eligible(it, day) } == true }) continue
            rows += Card(platform, c.title.ifBlank { "مقطع من الجوال" }, c.date, clip = c.id)
        }
        return rows.sortedByDescending { it.date }
    }

    private fun JsonObject.field(key: String) = (get(key) as? JsonPrimitive)?.contentOrNull.orEmpty()
    private fun JsonObject.rows(key: String) = (get(key) as? JsonArray)?.mapNotNull { it as? JsonObject }.orEmpty()
    internal fun parse(p: Performer, body: String, today: LocalDate): List<Card> {
        if (!eligible(p,today) || p.stashId.isBlank()) return emptyList()
        val data = Json.parseToJsonElement(body).jsonObject["data"] as? JsonObject ?: return emptyList()
        val artist = data["findPerformer"] as? JsonObject ?: return emptyList()
        if (artist.field("id") != p.stashId || artist.field("birth_date") != p.birth || !eligible(p,today)) return emptyList()
        val out = ArrayList<Card>()
        for (url in artist.rows("urls")) {
            val (name, link) = official(url.field("url")) ?: continue
            out += Card(name,p.name,link=link,profile=true)
        }
        for (scene in (data["queryScenes"] as? JsonObject)?.rows("scenes").orEmpty()) {
            val title = scene.field("title")
            val day = ClipFeed.parseDate(scene.field("release_date")) ?: continue
            if (title.isBlank() || Match.isExcluded(title) || day > today || !eligible(p,day)) continue
            val cast = scene.rows("performers")
            if (cast.none { (it["performer"] as? JsonObject)?.field("id") == p.stashId }) continue
            if (cast.any {
                val other = it["performer"] as? JsonObject
                other == null || isMinorBirth(other.field("birth_date"), day) || other.field("country").equals("JP",true)
            }) continue
            for (url in scene.rows("urls")) {
                val (name,link) = official(url.field("url")) ?: continue
                out += Card(name,title,day.toString(),link)
            }
        }
        return out.distinctBy { it.link }
    }

    suspend fun remote(p: Performer): Result = withContext(Dispatchers.IO) {
        val key = DiscoverKeys.stashKey()
        if (!eligible(p) || !Regex("[a-zA-Z0-9-]{8,64}").matches(p.stashId) || key.isBlank())
            return@withContext Result(emptyList(),"للروابط الإضافية تحتاج ربط StashDB ومعرّف الممثلة")
        val query = "query(\$id:ID!){findPerformer(id:\$id){id birth_date urls{url}} " +
            "queryScenes(input:{performers:{value:[\$id],modifier:INCLUDES},sort:DATE,direction:DESC,per_page:100})" +
            "{scenes{title release_date urls{url} performers{performer{id birth_date country}}}}}"
        val body = buildJsonObject {
            put("query",query)
            put("variables",buildJsonObject { put("id",p.stashId) })
        }
        try {
            val req = Request.Builder().url("https://stashdb.org/graphql")
                .header("ApiKey",key).post(body.toString().toRequestBody("application/json".toMediaType())).build()
            val cards = api.newCall(req).execute().use { r ->
                if (!r.isSuccessful) error("status")
                val source = r.body?.source() ?: error("empty")
                if (source.request(1024L*1024)) error("limit")
                parse(p,source.readUtf8(),LocalDate.now())
            }
            Result(cards, if (cards.isEmpty()) "ما لقينا روابط رسمية مؤكدة" else "روابط رسمية من StashDB · آخر ١٠٠ عمل مفهرس")
        } catch (e: CancellationException) { throw e }
          catch (_: Exception) { Result(emptyList(),"تعذّر تحديث الروابط الرسمية") }
    }

    fun empireSearch(name: String) = "https://www.adultempire.com/performer/search?q=" + URLEncoder.encode(name,"UTF-8")
    private val anchor = Regex("""(?is)<a\b([^>]{0,1600})>(.{0,1400}?)</a>""")
    private val href = Regex("""(?i)\bhref\s*=\s*["']([^"']+)["']""")
    private val alias = Regex("""(?i)(?:aliases|alias)\s*:\s*([^<\r\n]{2,180})""")
    private val tags = Regex("<[^>]+>")
    internal fun profile(html: String, name: String): String? {
        val wanted = PerformerMatcher.tokens(name)
        if (wanted.size < 2) return null
        return anchor.findAll(html).mapNotNull { m ->
            val raw = href.find(m.groupValues[1])?.groupValues?.get(1) ?: return@mapNotNull null
            val link = official("https://www.adultempire.com/".toHttpUrlOrNull()?.resolve(raw)?.toString().orEmpty())
            if (link?.first != "AdultEmpire" || !link.second.contains("/performer/")) return@mapNotNull null
            if (PerformerMatcher.tokens(Sites.unescape(tags.replace(m.groupValues[2], " "))) != wanted) return@mapNotNull null
            link.second
        }.distinct().take(2).singleOrNull()
    }

    suspend fun empire(p: Performer): Result = withContext(Dispatchers.IO) {
        if (!eligible(p)) return@withContext Result(emptyList(),"العمر مو مؤكّد")
        try {
            val page = profile(Sites.get(empireSearch(p.name),maxBytes=800_000L),p.name)
                ?: return@withContext Result(emptyList(),"ما لقينا تطابق واضح في AdultEmpire")
            val html = Sites.get(page,maxBytes=800_000L)
            val names = alias.find(html)?.groupValues?.get(1)?.let { Sites.unescape(it).trim() }.orEmpty()
            Result(listOf(Card("AdultEmpire",p.name,link=page,profile=true)),
                if (names.isBlank()) "تطابق بالاسم فقط · ما غيّرنا المكتبة" else "أسماء للمراجعة من AdultEmpire · $names")
        } catch (e: CancellationException) { throw e }
          catch (_: Exception) { Result(emptyList(),"تعذّر الاتصال بـ AdultEmpire") }
    }
}
