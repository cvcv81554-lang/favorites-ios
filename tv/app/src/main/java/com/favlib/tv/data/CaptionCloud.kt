package com.favlib.tv.data

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.put
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.util.concurrent.TimeUnit

/**
 * His own Cloudflare account (Workers AI): hears the sound and translates, so captions need no phone.
 * The key comes from the phone in a sync round and stays in [SecretStore]. Never logged; no titles or addresses are sent.
 */
object CaptionCloud {
    class Trouble(val why: String) : Exception(why)
    /** [words] of each line with their own times, and how [sure] it is of it (0 = very, −1 = hardly), when the model gave them. */
    class Heard(val lines: List<CaptionCue>, val language: String, val words: List<List<CaptionCue>> = emptyList(), val sure: List<Double> = emptyList())

    private const val EAR = "@cf/openai/whisper-large-v3-turbo"
    private const val MISTRAL = "@cf/mistralai/mistral-small-3.1-24b-instruct"
    @Volatile private var store: SecretStore? = null
    @Volatile private var account = ""
    @Volatile private var token = ""
    @Volatile private var model = MISTRAL
    /** Checks the first translation. */
    @Volatile private var editor = MISTRAL
    /** Neurons used today by this TV, about: (day, amount). Cloudflare's free day is UTC. */
    private var sp: android.content.SharedPreferences? = null
    private val day: Long get() = System.currentTimeMillis() / 86_400_000L
    const val FREE = 10_000
    val used: Int get() = sp?.let { if (it.getLong("day", 0) == day) it.getFloat("used", 0f).toInt() else 0 } ?: 0
    @Synchronized private fun spend(n: Double) { sp?.let { it.edit().putFloat("used", used + n.toFloat()).putLong("day", day).apply() } }
    /** Neurons for a million tokens in and out (Cloudflare's price page, Dec 2026). */
    private fun price(m: String): Pair<Int, Int> = when {
        "mistral-small" in m -> 31_876 to 50_488
        "qwen3-30b" in m -> 4_625 to 30_475
        "qwen3.8" in m -> 40_909 to 290_909
        else -> 40_000 to 200_000
    }
    fun attachCount(ctx: android.content.Context) { sp = ctx.applicationContext.getSharedPreferences("cap_credit", 0) }
    /** «باقي … من رصيد اليوم». */
    fun left(): String {
        if (!installed) return ""
        if (!ready && trouble.isNotEmpty()) return trouble
        val p = ((FREE - used) * 100 / FREE).coerceIn(0, 100)
        return "باقي تقريبًا $p٪ من رصيد اليوم المجاني"
    }
    @Volatile private var restUntil = 0L
    @Volatile var trouble = ""; private set
    private var fromPhone = false
    private val json = Json { ignoreUnknownKeys = true; isLenient = true }
    private val http by lazy { OkHttpClient.Builder().connectTimeout(20, TimeUnit.SECONDS).writeTimeout(90, TimeUnit.SECONDS).readTimeout(120, TimeUnit.SECONDS).build() }

    val installed: Boolean get() = account.isNotEmpty() && token.isNotEmpty()
    val ready: Boolean get() = installed && System.currentTimeMillis() >= restUntil

    fun attach(s: SecretStore, scope: CoroutineScope) {
        store = s
        scope.launch(Dispatchers.IO) {
            val a = s.get("cf_account").orEmpty(); val t = s.get("cf_token").orEmpty(); val m = s.get("cf_model").orEmpty(); val e = s.get("cf_review").orEmpty()
            synchronized(this@CaptionCloud) { if (!fromPhone) { account = a; token = t; if (m.startsWith("@cf/")) model = m; if (e.startsWith("@cf/")) editor = e } }
        }
    }
    /** null = not sent (keep), "" = removed on the phone. */
    fun fromPhone(a: String?, t: String?, m: String?, e: String? = null): Unit = synchronized(this) {
        if (a == null || t == null) return
        fromPhone = true
        val now = a.trim().filter { it.isLetterOrDigit() }
        if (now != account || t.trim() != token) { account = now; token = t.trim(); restUntil = 0; trouble = ""; store?.put("cf_account", account); store?.put("cf_token", token) }
        if (m != null && m.startsWith("@cf/") && m != model) { model = m; store?.put("cf_model", m) }
        if (e != null && e.startsWith("@cf/") && e != editor) { editor = e; store?.put("cf_review", e) }
    }

    private suspend fun post(path: String, body: JsonObject): JsonObject = withContext(Dispatchers.IO) {
        val r = Request.Builder().url("https://api.cloudflare.com/client/v4/accounts/$account/ai/$path").header("Authorization", "Bearer $token")
            .post(body.toString().toRequestBody("application/json".toMediaType())).build()
        val (code, text) = try { http.newCall(r).execute().use { it.code to it.body?.string().orEmpty() } } catch (e: java.io.IOException) { throw Trouble("النت ما وصل للمترجم") }
        if (code == 200) runCatching { json.parseToJsonElement(text) as JsonObject }.getOrNull()?.let { trouble = ""; return@withContext it }
        val (why, rest) = when {
            code == 401 || code == 403 -> "المفتاح ما يفتح الحساب" to 3_600_000L
            code == 404 -> "رقم الحساب غلط" to 3_600_000L
            code == 429 && ("4006" in text || "neurons" in text.lowercase()) -> "خلص رصيد اليوم المجاني" to (86_400_000L - System.currentTimeMillis() % 86_400_000L + 60_000L)
            code == 429 -> "الخدمة مشغولة" to 30_000L
            else -> "المترجم ما رد ($code)" to 15_000L
        }
        trouble = why; restUntil = System.currentTimeMillis() + rest
        throw Trouble(why)
    }

    /** What is said in [part], with the times of the video. [language]: known already, or null to find it. */
    /** [close]: the second time, one unclear sentence: nothing of it is filtered out. */
    suspend fun hear(part: SoundPart, language: String?, close: Boolean = false): Heard {
        val audio = withContext(Dispatchers.Default) { java.util.Base64.getEncoder().encodeToString(part.wav()) }
        val o = post("run/$EAR", buildJsonObject {
            put("audio", audio); put("task", "transcribe"); put("vad_filter", !close); put("condition_on_previous_text", false)
            if (language != null) put("language", language)
        })
        spend((part.to - part.from) / 60 * 46.63)
        return heard(o["result"] as? JsonObject ?: o, part.from, part.to)
    }

    internal fun heard(o: JsonObject, from: Double, to: Double): Heard {
        fun JsonObject.num(k: String) = (this[k] as? JsonPrimitive)?.doubleOrNull
        class Seg(val c: CaptionCue, val words: List<CaptionCue>, val sure: Double)
        val lines = (o["segments"] as? JsonArray).orEmpty().mapNotNull { e ->
            val s = e as? JsonObject ?: return@mapNotNull null
            val text = (s["text"] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
            val a = s.num("start") ?: return@mapNotNull null
            val b = s.num("end") ?: return@mapNotNull null
            if (CaptionRules.empty(text) || (s.num("no_speech_prob") ?: 0.0) > 0.8 || (s.num("compression_ratio") ?: 0.0) > 2.6) return@mapNotNull null
            val words = ArrayList<CaptionCue>()
            for (x in (s["words"] as? JsonArray).orEmpty()) {
                val o2 = x as? JsonObject ?: continue
                val word = (o2["word"] as? JsonPrimitive)?.contentOrNull ?: continue
                words += CaptionCue(from + (o2.num("start") ?: continue), from + (o2.num("end") ?: continue), word)
            }
            CaptionCue(from + a, minOf(to, from + maxOf(b, a + 0.4)), text).takeIf { it.e > it.s }?.let { Seg(it, words, s.num("avg_logprob") ?: 0.0) }
        }
        // the same sentence again and again is the model's, not hers
        val real = lines.filterIndexed { i, c -> i < 2 || lines[i - 1].c.t != c.c.t || lines[i - 2].c.t != c.c.t }
        val lang = ((o["transcription_info"] as? JsonObject)?.get("language") as? JsonPrimitive)?.contentOrNull.orEmpty()
        return Heard(real.map { it.c }, lang, real.map { it.words }, real.map { it.sure })
    }

    /** Line → Arabic; what is missing twice stays out. */
    suspend fun arabic(lines: List<String>, before: List<String>, cast: String = ""): Map<Int, String> {
        val got = HashMap(CaptionRules.read(ask(model, CaptionRules.SYSTEM, cast + CaptionRules.user(lines, before)), lines.size))
        val left = lines.indices.filter { it !in got }
        if (left.isNotEmpty()) try {
            CaptionRules.read(ask(model, CaptionRules.SYSTEM, cast + CaptionRules.user(left.map { lines[it] }, before)), left.size).forEach { (n, t) -> got[left[n]] = t }
        } catch (e: Trouble) { if (got.isEmpty()) throw e }
        return got
    }
    /** The final Arabic of [lines] after a look at the whole scene. */
    suspend fun review(lines: List<CaptionLine>, before: List<CaptionLine>, after: List<CaptionLine>, cast: String): Map<Int, String> =
        CaptionRules.read(ask(editor, CaptionRules.REVIEW, cast + CaptionRules.review(lines, before, after)), lines.size, hide = true)
    /** «نبذة»: two lines about the story, from what is said in it. "" = nothing good came. */
    suspend fun about(lines: List<String>): String {
        val t = ask(editor, CaptionRules.ABOUT, CaptionRules.dialogue(lines), 0.3).substringAfterLast("</think>").replace(Regex("\\s+"), " ").trim()
        return if (t.length in 20..420 && t.count { it in '\u0620'..'\u064A' } > t.length / 2) t else ""
    }
    /** «هذا السطر غلط». */
    suspend fun again(line: CaptionLine, before: List<CaptionLine>, after: List<CaptionLine>, cast: String): String? =
        CaptionRules.read(ask(editor, CaptionRules.SYSTEM, cast + CaptionRules.again(line, before, after), 0.6), 1)[0]

    private suspend fun ask(m: String, system: String, user: String, heat: Double = 0.2): String {
        val o = post("v1/chat/completions", buildJsonObject {
            put("model", m); put("temperature", heat); put("max_tokens", 4096)
            if ("qwen3.8" in m) put("chat_template_kwargs", buildJsonObject { put("enable_thinking", false) })
            put("messages", buildJsonArray {
                add(buildJsonObject { put("role", "system"); put("content", system) })
                add(buildJsonObject { put("role", "user"); put("content", user + if ("qwen3-" in m) "\n/no_think" else "") })
            })
        })
        (o["usage"] as? JsonObject)?.let { u ->
            val (i, t) = price(m)
            spend((((u["prompt_tokens"] as? JsonPrimitive)?.doubleOrNull ?: 0.0) * i + ((u["completion_tokens"] as? JsonPrimitive)?.doubleOrNull ?: 0.0) * t) / 1e6)
        }
        val answer = ((o["choices"] as? JsonArray)?.firstOrNull() as? JsonObject)?.get("message") as? JsonObject
        return (answer?.get("content") as? JsonPrimitive)?.contentOrNull.orEmpty()
    }
}
