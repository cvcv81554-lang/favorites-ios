package com.favlib.tv.sites

import com.favlib.tv.data.Graph
import com.favlib.tv.discover.DiscoverKeys
import com.favlib.tv.watch.normTitle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/** One performer of a scene: her StashDB id and name, and the name written on this scene ("" = the same). */
internal data class SceneCredit(val id: String, val name: String, val credited: String)

/**
 * The name a performer used in one scene (StashDB keeps it per scene). Video sites title the scene with that name,
 * so a search with her usual name misses it. Needs the StashDB key and a work that came from StashDB; read once per run.
 */
internal object SceneCredits {
    private val SCENE = Regex("^https://stashdb\\.org/scenes/([0-9a-fA-F-]{36})/?$")
    private val http by lazy {
        com.favlib.tv.watch.AddonClient.http.newBuilder().callTimeout(6, java.util.concurrent.TimeUnit.SECONDS).build()
    }
    private val cache = object : LinkedHashMap<String, List<SceneCredit>>(32, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, List<SceneCredit>>?) = size > 200
    }

    fun sceneId(url: String): String? = SCENE.find(url.trim())?.groupValues?.get(1)?.lowercase()

    fun parse(raw: String): List<SceneCredit> {
        val root = Json.parseToJsonElement(raw) as? JsonObject ?: return emptyList()
        val rows = ((root["data"] as? JsonObject)?.get("findScene") as? JsonObject)?.get("performers") as? JsonArray ?: return emptyList()
        fun JsonObject.str(k: String) = (get(k) as? JsonPrimitive)?.contentOrNull.orEmpty().trim()
        return rows.filterIsInstance<JsonObject>().mapNotNull { r ->
            val p = r["performer"] as? JsonObject ?: return@mapNotNull null
            SceneCredit(p.str("id"), p.str("name"), r.str("as"))
        }
    }

    /** For each of [performers]: the other name she has in this scene, or "". [idOf]: her StashDB id. */
    fun pair(performers: List<String>, credits: List<SceneCredit>, idOf: (String) -> String): List<String> = performers.map { n ->
        val id = idOf(n)
        val c = credits.firstOrNull { id.isNotEmpty() && it.id == id } ?: credits.firstOrNull { normTitle(it.name) == normTitle(n) }
        // when her record has another main name than the library, the site may use either: the credited one, else StashDB's
        val used = c?.let { it.credited.ifEmpty { it.name } }.orEmpty()
        used.takeIf { it.length in 3..60 && normTitle(it).isNotEmpty() && normTitle(it) != normTitle(n) }.orEmpty()
    }

    /** [q] with the credited names filled in; unchanged without a key, a StashDB scene or an answer. */
    suspend fun fill(q: SiteQuery): SiteQuery {
        if (q.performers.isEmpty() || q.credits.isNotEmpty()) return q
        val id = sceneId(q.source) ?: return q
        val credits = synchronized(cache) { cache[id] } ?: load(id) ?: return q
        val names = pair(q.performers, credits) { n ->
            Graph.library.snapshot.value.performers.firstOrNull { it.name == n }?.stashId.orEmpty()
        }
        return if (names.all { it.isEmpty() }) q else q.copy(credits = names)
    }

    private suspend fun load(id: String): List<SceneCredit>? {
        val key = DiscoverKeys.stashKey()
        if (key.isEmpty()) return null
        return try {
            withTimeoutOrNull(6_000) {
                runInterruptible(Dispatchers.IO) {
                    val body = buildJsonObject {
                        put("query", "query(\$id:ID!){findScene(id:\$id){performers{as performer{id name}}}}")
                        putJsonObject("variables") { put("id", id) }
                    }.toString()
                    val req = Request.Builder().url("https://stashdb.org/graphql").header("ApiKey", key)
                        .post(body.toRequestBody("application/json".toMediaType())).build()
                    http.newCall(req).execute().use { r -> if (r.isSuccessful) r.body?.string()?.let { parse(it) } else null }
                }
            }?.also { synchronized(cache) { cache[id] = it } }
        } catch (e: CancellationException) { throw e } catch (e: Exception) { null }
    }
}
