package com.favlib.tv.sites

import com.favlib.tv.data.Performer
import com.favlib.tv.discover.DiscoverKeys
import com.favlib.tv.watch.PerformerMatcher
import com.favlib.tv.watch.normTitle
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.withTimeoutOrNull
import kotlinx.serialization.json.*
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody

/**
 * Which of a performer's names belong to her alone. A name another working performer also uses (StashDB) or another library
 * performer has, and one-word names, are still searched, but they never prove a result by themselves ([HitRules.Her]).
 */
object AliasGuard {
    private const val TTL = 45L * 24 * 3600_000
    private var prefs: android.content.SharedPreferences? = null
    internal fun init(p: android.content.SharedPreferences) { prefs = p }
    private val http by lazy { com.favlib.tv.watch.AddonClient.http.newBuilder().callTimeout(12, java.util.concurrent.TimeUnit.SECONDS).build() }

    /** Every name of hers, the main one first, without repeats. */
    internal fun names(p: Performer): List<String> {
        val out = LinkedHashMap<String, String>()
        for (raw in listOf(p.name) + p.aliases.split(Regex("[,،;/|\\n]"))) {
            val v = raw.trim().removePrefix("=").trim()
            val t = PerformerMatcher.tokens(v)
            // one word: at least four letters («Mia» alone finds everybody)
            if (t.isEmpty() || (out.isNotEmpty() && t.size == 1 && t[0].length < 4)) continue
            out.putIfAbsent(normTitle(v), v)
        }
        return out.values.toList()
    }

    /** [names] split into hers alone and shared. [taken]: names other women use, null when nobody could be asked
     * (then no alias proves anything alone). An alias forced with «=» is always hers. */
    internal fun split(p: Performer, library: List<Performer>, taken: Set<String>?): HitRules.Her {
        val forced = p.aliases.split(Regex("[,،;/|\\n]")).map { it.trim() }.filter { it.startsWith("=") }.map { normTitle(it.drop(1)) }.toSet()
        val others = HashSet<List<String>>()
        val me = PerformerMatcher.tokens(p.name)
        for (o in library) if (o.id != p.id && PerformerMatcher.tokens(o.name) != me)
            for (a in listOf(o.name) + o.aliases.split(Regex("[,،;/|\\n]"))) others.add(PerformerMatcher.tokens(a))
        val (firm, loose) = names(p).withIndex().partition { (i, n) ->
            val t = PerformerMatcher.tokens(n)
            i == 0 || normTitle(n) in forced || (taken != null && t.size >= 2 && t !in others && normTitle(n) !in taken && PerformerMatcher.acceptable(t, primary = false))
        }
        return HitRules.Her(firm.map { it.value }, loose.map { it.value })
    }

    /** [wrong]: titles he said are not her. An alias behind two of them stops proving anything alone. */
    suspend fun of(p: Performer, library: List<Performer>, wrong: List<String> = emptyList()): HitRules.Her =
        split(p, library, taken(p)?.let { it + misleading(p, wrong) })

    internal fun misleading(p: Performer, wrong: List<String>): Set<String> {
        if (wrong.size < 2) return emptySet()
        val t = wrong.map { " " + normTitle(it) + " " }
        return names(p).drop(1).map { normTitle(it) }.filter { n -> t.count { " $n " in it } >= 2 }.toSet()
    }

    /** Names of hers other performers with some work also have; null when StashDB can't be asked. Asked once in 45 days. */
    private suspend fun taken(p: Performer): Set<String>? {
        val ask = names(p).drop(1).filter { PerformerMatcher.tokens(it).size >= 2 }.take(24)
        val token = DiscoverKeys.stashKey()
        if (ask.isEmpty()) return emptySet()
        val key = "names." + p.id
        var known: Set<String>? = null
        val sig = ask.joinToString("|") { normTitle(it) }.hashCode().toString()
        prefs?.getString(key, null)?.split('\n')?.let { l ->
            if (l.size >= 2 && l[0] == sig) {
                known = l.drop(2).toSet()
                if (System.currentTimeMillis() - (l[1].toLongOrNull() ?: 0) < TTL) return known
            }
        }
        if (token.isEmpty() || p.stashId.isBlank()) return known
        val out = HashSet<String>()
        for (part in ask.chunked(8)) out += (try { query(part, p.stashId, token) } catch (e: CancellationException) { throw e } catch (e: Exception) { null } ?: return known)
        prefs?.edit()?.putString(key, (listOf(sig, System.currentTimeMillis().toString()) + out).joinToString("\n"))?.apply()
        return out
    }

    private suspend fun query(names: List<String>, mine: String, token: String): Set<String>? = withTimeoutOrNull(12_000) {
        runInterruptible(Dispatchers.IO) {
            val body = buildJsonObject {
                put("query", "query(" + names.indices.joinToString(",") { "\$n$it:String!" } + "){" +
                    names.indices.joinToString(" ") { "n$it:searchPerformer(term:\$n$it,limit:10){id name aliases scene_count}" } + "}")
                putJsonObject("variables") { names.forEachIndexed { i, n -> put("n$i", n) } }
            }.toString()
            val req = Request.Builder().url("https://stashdb.org/graphql").header("ApiKey", token)
                .post(body.toRequestBody("application/json".toMediaType())).build()
            http.newCall(req).execute().use { r -> if (r.isSuccessful) r.body?.string()?.let { parse(it, names, mine) } else null }
        }
    }

    internal fun parse(raw: String, names: List<String>, mine: String): Set<String>? {
        val data = (Json.parseToJsonElement(raw) as? JsonObject)?.get("data") as? JsonObject ?: return null
        return names.withIndex().filter { (i, n) ->
            (data["n$i"] as? JsonArray).orEmpty().filterIsInstance<JsonObject>().any { o ->
                fun s(k: String) = (o[k] as? JsonPrimitive)?.contentOrNull.orEmpty()
                s("id") != mine && (s("scene_count").toIntOrNull() ?: 0) >= 3 && (normTitle(s("name")) == normTitle(n) ||
                    (o["aliases"] as? JsonArray).orEmpty().any { normTitle((it as? JsonPrimitive)?.contentOrNull.orEmpty()) == normTitle(n) })
            }
        }.map { normTitle(it.value) }.toSet()
    }
}
