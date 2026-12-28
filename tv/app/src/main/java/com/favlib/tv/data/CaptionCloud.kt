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
    class Heard(val lines: List<CaptionCue>, val language: String)

    private const val EAR = "@cf/openai/whisper-large-v3-turbo"
    private const val MISTRAL = "@cf/mistralai/mistral-small-3.1-24b-instruct"
    @Volatile private var store: SecretStore? = null
    @Volatile private var account = ""
    @Volatile private var token = ""
    @Volatile private var model = MISTRAL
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
            val a = s.get("cf_account").orEmpty(); val t = s.get("cf_token").orEmpty(); val m = s.get("cf_model").orEmpty()
            synchronized(this@CaptionCloud) { if (!fromPhone) { account = a; token = t; if (m.startsWith("@cf/")) model = m } }
        }
    }
    /** null = not sent (keep), "" = removed on the phone. */
    fun fromPhone(a: String?, t: String?, m: String?): Unit = synchronized(this) {
        if (a == null || t == null) return
        fromPhone = true
        val now = a.trim().filter { it.isLetterOrDigit() }
        if (now != account || t.trim() != token) { account = now; token = t.trim(); restUntil = 0; trouble = ""; store?.put("cf_account", account); store?.put("cf_token", token) }
        if (m != null && m.startsWith("@cf/") && m != model) { model = m; store?.put("cf_model", m) }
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
    suspend fun hear(part: SoundPart, language: String?): Heard {
        val audio = withContext(Dispatchers.Default) { java.util.Base64.getEncoder().encodeToString(part.wav()) }
        val o = post("run/$EAR", buildJsonObject {
            put("audio", audio); put("task", "transcribe"); put("vad_filter", true); put("condition_on_previous_text", false)
            if (language != null) put("language", language)
        })
        return heard(o["result"] as? JsonObject ?: o, part.from, part.to)
    }

    internal fun heard(o: JsonObject, from: Double, to: Double): Heard {
        fun JsonObject.num(k: String) = (this[k] as? JsonPrimitive)?.doubleOrNull
        val lines = (o["segments"] as? JsonArray).orEmpty().mapNotNull { e ->
            val s = e as? JsonObject ?: return@mapNotNull null
            val text = (s["text"] as? JsonPrimitive)?.contentOrNull?.trim().orEmpty()
            val a = s.num("start") ?: return@mapNotNull null
            val b = s.num("end") ?: return@mapNotNull null
            if (CaptionRules.empty(text) || (s.num("no_speech_prob") ?: 0.0) > 0.8 || (s.num("compression_ratio") ?: 0.0) > 2.6) return@mapNotNull null
            CaptionCue(from + a, minOf(to, from + maxOf(b, a + 0.4)), text).takeIf { it.e > it.s }
        }
        // the same sentence again and again is the model's, not hers
        val real = lines.filterIndexed { i, c -> i < 2 || lines[i - 1].t != c.t || lines[i - 2].t != c.t }
        val lang = ((o["transcription_info"] as? JsonObject)?.get("language") as? JsonPrimitive)?.contentOrNull.orEmpty()
        return Heard(real, lang)
    }

    /** Line → Arabic; what is missing twice stays out. */
    suspend fun arabic(lines: List<String>, before: List<String>): Map<Int, String> {
        val got = HashMap(CaptionRules.read(ask(lines, before), lines.size))
        val left = lines.indices.filter { it !in got }
        if (left.isNotEmpty()) try {
            CaptionRules.read(ask(left.map { lines[it] }, before), left.size).forEach { (n, t) -> got[left[n]] = t }
        } catch (e: Trouble) { if (got.isEmpty()) throw e }
        return got
    }
    private suspend fun ask(lines: List<String>, before: List<String>): String {
        val o = post("v1/chat/completions", buildJsonObject {
            put("model", model); put("temperature", 0.2); put("max_tokens", 4096)
            put("messages", buildJsonArray {
                add(buildJsonObject { put("role", "system"); put("content", CaptionRules.SYSTEM) })
                add(buildJsonObject { put("role", "user"); put("content", CaptionRules.user(lines, before) + if ("qwen3" in model) "\n/no_think" else "") })
            })
        })
        val m = ((o["choices"] as? JsonArray)?.firstOrNull() as? JsonObject)?.get("message") as? JsonObject
        return (m?.get("content") as? JsonPrimitive)?.contentOrNull.orEmpty()
    }
}
