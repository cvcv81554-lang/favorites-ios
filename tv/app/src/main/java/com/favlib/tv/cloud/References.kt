package com.favlib.tv.cloud

import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import com.favlib.tv.discover.DiscoverKeys
import com.favlib.tv.watch.normTitle
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.*
import okhttp3.*
import okhttp3.HttpUrl.Companion.toHttpUrlOrNull
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.RequestBody.Companion.toRequestBody
import java.time.Duration
import java.util.concurrent.TimeUnit
import kotlin.math.abs

@Serializable internal data class Reference(val seconds: Int=0, val pictures: List<String> = emptyList(),
    val page: String="", val conflict: Boolean=false,
    /** OSHASH values other people submitted for this scene (StashDB): compared on the TV, never sent. */
    val hashes: List<String> = emptyList()) {
    fun plus(other: Reference): Reference {
        val disputed = conflict || other.conflict || (seconds>0 && other.seconds>0 && abs(seconds-other.seconds)>3)
        return Reference(if (disputed) 0 else seconds.takeIf { it>0 } ?: other.seconds,
            (pictures+other.pictures).distinct().take(6),page.ifBlank { other.page },disputed,(hashes+other.hashes).distinct().take(80))
    }
}

// Query only by the linked library artist. No private file names, dates or frames leave the TV.
internal object References {
    private val client = com.favlib.tv.watch.AddonClient.http.newBuilder().followRedirects(false).followSslRedirects(false)
        .callTimeout(10,TimeUnit.SECONDS).build()
    private val identity = Regex("[a-zA-Z0-9-]{1,80}")
    private val oshashForm = Regex("[0-9a-f]{16}")
    private fun read(request: Request): String {
        return client.newCall(request).execute().use { response ->
            require(response.isSuccessful)
            val source=checkNotNull(response.body).source()
            require(!source.request(6L*1024*1024))
            source.readUtf8()
        }
    }
    private fun JsonObject.str(field:String)=(get(field) as? JsonPrimitive)?.contentOrNull.orEmpty()
    private fun JsonObject.obj(field:String)=get(field) as? JsonObject ?: JsonObject(emptyMap())
    private fun JsonObject.rows(field:String)=(get(field) as? JsonArray)?.filterIsInstance<JsonObject>().orEmpty()
    private fun secure(raw:String): HttpUrl? = raw.toHttpUrlOrNull()?.takeIf {
        it.isHttps && it.port==443 && it.username.isEmpty() && it.password.isEmpty() && it.query==null && it.fragment==null
    }
    fun studioPage(raw:String) = secure(raw)?.takeIf {
        it.host in setOf("wowgirls.com","www.wowgirls.com") && it.encodedPath.length>2
    }?.toString().orEmpty()
    private fun picture(raw:String): String? = secure(raw)?.takeIf { url ->
        listOf("stashdb.org","theporndb.net","theporndb.com","wowgirls.com").any { url.host==it || url.host.endsWith("."+it) }
    }?.toString()
    private fun references(values:List<String>) = values.mapNotNull(::picture).distinct().take(6)

    internal fun parse(raw:String,stash:Boolean,works:List<Work>): Pair<Int,Map<String,Reference>> {
        val root=Json.parseToJsonElement(raw).jsonObject
        val rows=if(stash) root.obj("data").obj("queryScenes").rows("scenes") else root.rows("data")
        val out=mutableMapOf<String,Reference>()
        for (s in rows) {
            val title=normTitle(s.str("title"))
            val studio=s.obj(if(stash) "studio" else "site").str("name")
            val date=s.str(if(stash) "release_date" else "date").take(10)
            val id=s.str("id")
            if (!identity.matches(id)) continue
            val work=works.singleOrNull { w ->
                (stash && w.u=="https://stashdb.org/scenes/"+id) ||
                    (title.isNotEmpty() && normTitle(w.t)==title && sameStudio(w.s,studio) && date==w.date && date.length==10)
            } ?: continue
            val photos=if(stash) s.rows("images").map { it.str("url") } else
                listOf(s.str("image"),s.obj("background").str("full"),s.obj("posters").str("large"),s.str("poster")) +
                    s.rows("screenshots").map { it.str("url") }
            val page=(s.rows("urls").map { it.str("url") } + s.str("url")).map(::studioPage).firstOrNull { it.isNotEmpty() }.orEmpty()
            val duration=s.str("duration").toDoubleOrNull()?.toInt()?.takeIf { it in 181..43200 } ?: 0
            val hashes=if(stash) s.rows("fingerprints").filter { it.str("algorithm")=="OSHASH" }
                .map { it.str("hash").lowercase() }.filter { oshashForm.matches(it) }.distinct().take(80) else emptyList()
            val ref=Reference(duration,references(photos),page,hashes=hashes)
            out[work.key]=out[work.key]?.plus(ref) ?: ref
        }
        return rows.size to out
    }

    fun catalog(person:Performer,works:List<Work>,stop:()->Boolean): Map<String,Reference> {
        val result=mutableMapOf<String,Reference>()
        for (stash in listOf(true,false)) {
            val token=if(stash) DiscoverKeys.stashKey() else DiscoverKeys.tpdbKey()
            val id=if(stash) person.stashId else person.pdbId
            if (token.isBlank() || !identity.matches(id)) continue
            val size=if(stash) 50 else 100   // fingerprints make StashDB pages heavy
            for (page in 1..(if(stash) 30 else 15)) {
                if (stop()) return result
                val data=runCatching {
                    val request=if (stash) {
                        val query="query(\$id:ID!,\$p:Int!){queryScenes(input:{performers:{value:[\$id],modifier:INCLUDES},page:\$p,per_page:50,sort:DATE,direction:DESC}){scenes{id title release_date duration studio{name} images{url} urls{url} fingerprints{hash algorithm}}}}"
                        val body=buildJsonObject {
                            put("query",query)
                            putJsonObject("variables") { put("id",id); put("p",page) }
                        }
                        Request.Builder().url("https://stashdb.org/graphql").header("ApiKey",token)
                            .post(body.toString().toRequestBody("application/json".toMediaType())).build()
                    } else Request.Builder().url("https://api.theporndb.net/performers/$id/scenes?page=$page&per_page=100&orderBy=recently_released")
                        .header("Authorization","Bearer "+token).header("Accept","application/json").build()
                    parse(read(request),stash,works)
                }.getOrNull() ?: break
                for ((k,ref) in data.second) result[k]=result[k]?.plus(ref) ?: ref
                if (data.first<size) break
            }
        }
        return result
    }

    private val scripts=Regex("""(?is)<script\b[^>]{0,500}application/ld\+json[^>]*>(.*?)</script>""")
    internal fun video(html:String,work:Work): Reference? {
        // One matcher for the whole page: on Android every Matcher copies its input to native memory until
        // GC, and findAll makes one per match (a likely cause of the TV's native-memory crashes).
        val blocks=ArrayList<JsonObject>()
        val m=scripts.toPattern().matcher(html)
        var n=0
        while (n<12 && m.find()) {
            n++
            val obj=runCatching { Json.parseToJsonElement(m.group(1).orEmpty()).jsonObject }.getOrNull() ?: continue
            blocks.add(obj)
            blocks.addAll(obj.rows("@graph"))
        }
        val videos=blocks.filter { it.str("@type")=="VideoObject" && normTitle(it.str("name"))==normTitle(work.t) }
        val row=videos.singleOrNull() ?: return null
        val seconds=runCatching { Duration.parse(row.str("duration")).seconds.toInt() }.getOrDefault(0)
        val photos=(row["thumbnailUrl"] as? JsonArray)?.mapNotNull { (it as? JsonPrimitive)?.contentOrNull }.orEmpty()
        return Reference(seconds.takeIf { it in 181..43200 } ?: 0,references(photos+row.str("thumbnailUrl")+row.str("image")))
    }
    fun publicInfo(page:String,work:Work): Reference? = runCatching {
        val url=studioPage(page)
        require(url.isNotEmpty() && work.t.isNotBlank())
        video(read(Request.Builder().url(url).build()),work)
    }.getOrNull()
}
