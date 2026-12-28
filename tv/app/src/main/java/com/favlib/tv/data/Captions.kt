package com.favlib.tv.data

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.serialization.Serializable
import java.io.File
import java.security.MessageDigest

/** One line of the Arabic captions the phone makes, in seconds of the video. */
@Serializable
data class CaptionCue(val s: Double = 0.0, val e: Double = 0.0, val t: String = "")

/** A sentence as it was heard ([o]) and its Arabic ([a]). [c]: 0 = first translation, 1 = checked, 2 = corrected on his word. */
@Serializable
data class CaptionLine(val s: Double, val e: Double, val o: String, val a: String, val c: Int = 0,
    /** How high the voice is ([VoicePitch]), 0 = not known. */ val f: Int = 0)

/** The captions of one video. The same rules as FavCore/Captions.swift. */
@Serializable
data class CaptionTrack(val key: String = "", val len: Double = 0.0, val cues: List<CaptionCue> = emptyList(), val heard: List<List<Double>> = emptyList(),
    /** Made on this TV: what the lines come from. Empty = from the phone. */ val src: List<CaptionLine> = emptyList(),
    /** «نبذة»: two lines about the story, from its dialogue. */ val about: String = "") {
    /** A copy of another length says its words at other times. */
    fun fits(k: String, l: Double) = key == k && kotlin.math.abs(len - l) <= 3

    /** What is said at [t]. */
    fun line(t: Double): String? {
        var lo = 0
        var hi = cues.size
        while (lo < hi) {
            val mid = (lo + hi) / 2
            if (cues[mid].s <= t) lo = mid + 1 else hi = mid
        }
        val c = cues.getOrNull(lo - 1) ?: return null
        return if (t < c.e) c.t else null
    }
    /** The first place not heard yet from [from], and where the next heard one starts. null = all of it is heard. */
    fun gap(from: Double): Pair<Double, Double>? {
        var a = maxOf(0.0, from)
        for (h in heard) {
            if (h.size != 2 || h[1] <= a + 0.5) continue
            if (h[0] > a + 0.5) return a to minOf(h[0], len)
            a = h[1]
        }
        return if (a < len - 2) a to len else null
    }
    /** Lines of a part heard now: they take the place of what was there. */
    fun plus(new: List<CaptionCue>, a: Double, b: Double): CaptionTrack {
        if (b <= a) return this
        val all = (cues.filter { it.s < a || it.s >= b } + new.filter { it.t.isNotBlank() && it.e > it.s }).sortedBy { it.s }
        val out = ArrayList<List<Double>>()
        for (x in (heard.filter { it.size == 2 } + listOf(listOf(a, b))).sortedBy { it[0] }) {
            val last = out.lastOrNull()
            if (last != null && x[0] <= last[1] + 0.5) out[out.size - 1] = listOf(last[0], maxOf(last[1], x[1])) else out += x
        }
        return copy(cues = all, heard = out)
    }
    /** Sentences of a part heard now. */
    fun plusLines(new: List<CaptionLine>, a: Double, b: Double): CaptionTrack {
        val all = (src.filter { it.s < a || it.s >= b } + new.filter { it.a.isNotBlank() && it.e > it.s }).sortedBy { it.s }
        return plus(emptyList(), a, b).copy(src = all).drawn(cues.isNotEmpty() && src.isEmpty())
    }
    /** Better Arabic for some sentences (by their start). */
    fun with(better: Map<Double, CaptionLine>): CaptionTrack = copy(src = src.map { better[it.s] ?: it }).drawn(false)
    private fun drawn(keepOld: Boolean): CaptionTrack {
        val made = CaptionRules.shown(src)
        if (!keepOld) return copy(cues = made)
        val from = src.firstOrNull()?.s ?: return this
        val to = src.last().e
        return copy(cues = (cues.filter { it.s < from || it.s >= to } + made).sortedBy { it.s })
    }
    val whole: Boolean get() = heard.any { it.size == 2 && it[0] <= 1 && it[1] >= len - 3 }
    /** Where the sentence said at [t], or the last one before it, starts. */
    fun sentence(t: Double): Double? = if (src.isNotEmpty()) src.lastOrNull { it.a.isNotBlank() && it.s <= t }?.s else cues.lastOrNull { it.s <= t }?.s
    fun heardAt(t: Double) = heard.any { it.size == 2 && t >= it[0] - 0.5 && t < it[1] }
}

/** v7: what the phone is asked to make captions for. */
@Serializable
data class CaptionWant(val key: String, val url: String, val headers: Map<String, String>? = null, val len: Double, val pos: Double = 0.0, val home: String = "")

@Serializable
data class CaptionsRequest(val key: String = "", val len: Double = 0.0, val cues: List<CaptionCue> = emptyList(), val heard: List<List<Double>> = emptyList(), val status: String = "", val done: Boolean = false,
    /** v9: the phone wants the lines this TV made for that video. */ val get: String? = null)

@Serializable
data class CaptionsResponse(val want: CaptionWant? = null, val track: CaptionTrack? = null)

/** v9: a video whose lines were made on this TV. [n] grows when they get better. */
@Serializable
data class CaptionMade(val key: String, val len: Double, val n: Int = 1)

/** A video whose captions are whole: for the «مترجم» mark, its row, and «نبذة» on its page. */
@Serializable
data class CaptionReady(val item: WatchItem, val about: String = "")

/** Where a maker puts what it makes: the video that plays ([Captions]), or one made ahead. */
interface CaptionBox {
    val now: CaptionTrack?
    fun put(t: CaptionTrack)
    fun tell(text: String)
}

/** Captions on this TV: the ones that came are kept here, so a video he saw with them has them without the phone. */
object Captions : CaptionBox {
    private const val KEEP = 200
    /** Set by the player that is up while captions are on and this video lacks some. */
    @Volatile var want: CaptionWant? = null
    var track by mutableStateOf<CaptionTrack?>(null); private set
    var status by mutableStateOf(""); private set
    /** The phone has answered for this video. */
    var answered by mutableStateOf(false); private set
    @Volatile private var dir: File? = null

    fun attach(ctx: Context) { if (dir == null) { dir = File(ctx.applicationContext.filesDir, "captions2"); Thread { synchronized(this) { loadReady() } }.start() } }   // 2: the better ear (Dec 2026), older lines are made again

    private fun file(key: String): File? = dir?.let { d ->
        File(d, MessageDigest.getInstance("SHA-256").digest(key.toByteArray()).take(12).joinToString("") { "%02x".format(java.util.Locale.US, it) } + ".json")
    }
    /** What is kept of this video. Not on the main thread. */
    fun read(key: String, len: Double): CaptionTrack? = file(key)?.let { JsonFile(it, CaptionTrack.serializer()).read() }?.takeIf { it.fits(key, len) }
    fun open(t: CaptionTrack?) { track = t; status = ""; answered = false }
    /** Made here ([com.favlib.tv.player.CaptionMaker]). Any thread but main: it saves. */
    override val now: CaptionTrack? get() = track
    @Synchronized override fun put(t: CaptionTrack) { if (track?.key == t.key) { track = t; save(t) } }
    override fun tell(text: String) = say(text)
    /** The last line he saw and when: «هذا السطر غلط» is about it. */
    @Volatile var lastAt = -1.0
    var lastLine by mutableStateOf("")
    /** Women known in the video that plays, and how many players show captions now. */
    @Volatile var women = 0
    @Volatile var playing = 0
    /** What is made here and the phone may take, the newest last. */
    @Volatile private var made: List<CaptionMade>? = null
    private fun index() = dir?.let { JsonFile(File(it.parentFile, "captions_made.json"), kotlinx.serialization.builtins.ListSerializer(CaptionMade.serializer())) }
    fun madeHere(): List<CaptionMade> = made ?: (index()?.read() ?: emptyList()).also { made = it }
    /** What plays now, for the row of ready ones. */
    @Volatile var item: WatchItem? = null
    /** Jumps in the video that plays (seconds). */
    @Volatile var seek: ((Double) -> Unit)? = null
    var ready by mutableStateOf<Map<String, CaptionReady>>(emptyMap()); private set
    private fun shelf() = dir?.let { JsonFile(File(it.parentFile, "captions_ready.json"), kotlinx.serialization.builtins.ListSerializer(CaptionReady.serializer())) }
    fun isReady(key: String?): Boolean = key != null && key in ready
    private fun loadReady() { ready = shelf()?.read().orEmpty().associateBy { it.item.key } }
    /** All of it is captioned. */
    @Synchronized fun noteReady(t: CaptionTrack, x: WatchItem?) {
        if (!t.whole || t.cues.isEmpty() || x == null || x.key != t.key) return
        val old = ready[t.key]
        val new = CaptionReady(x.copy(metas = if (x.metas.isNotEmpty()) x.metas else old?.item?.metas.orEmpty()), t.about.ifEmpty { old?.about.orEmpty() })
        if (old == new) return
        val all = (ready - t.key + (t.key to new)).entries.toList().takeLast(KEEP)
        ready = all.associate { it.key to it.value }
        try { shelf()?.write(all.map { it.value }) } catch (e: java.io.IOException) { FavLog.w("captions shelf not saved") }
    }
    @Synchronized fun noteMade(t: CaptionTrack) {
        if (t.src.isEmpty()) return
        val old = madeHere().firstOrNull { it.key == t.key }
        val all = (madeHere().filter { it.key != t.key } + CaptionMade(t.key, t.len, (old?.n ?: 0) + 1)).takeLast(40)
        made = all
        try { index()?.write(all) } catch (e: java.io.IOException) { FavLog.w("captions index not saved") }
        RemoteBus.touch()
    }
    fun say(text: String) { status = text; answered = true }
    fun begin(key: String, len: Double) { if (track?.fits(key, len) != true) track = CaptionTrack(key, len) }
    fun close() { want = null; track = null; status = ""; answered = false; lastAt = -1.0; lastLine = "" }

    /** From the phone, on a server thread. The answer: what the TV wants now. */
    fun receive(r: CaptionsRequest): CaptionsResponse {
        val w = want
        if (r.get != null) {
            val m = madeHere().firstOrNull { it.key == r.get }
            return CaptionsResponse(w, m?.let { read(it.key, it.len) }?.copy(src = emptyList()))
        }
        if (w != null && w.key == r.key && kotlin.math.abs(w.len - r.len) <= 3) {
            val t = CaptionTrack(r.key, r.len, r.cues.filter { it.t.isNotBlank() && it.e > it.s }.sortedBy { it.s }.take(8000), r.heard.filter { it.size == 2 })
            // a phone that starts over does not take away what is here
            if (t.heard.sumOf { it[1] - it[0] } >= (track?.heard?.sumOf { it[1] - it[0] } ?: 0.0)) {
                track = t
                if (t.heard.isNotEmpty()) save(t)
            }
            status = r.status.take(120)
            answered = true
            if (r.done) want = null
        } else if (r.done && r.key.isNotEmpty() && r.len > 0 && r.heard.isNotEmpty()) {
            // made ahead («جهّز ترجمته»): kept until he plays it
            if (read(r.key, r.len)?.src.isNullOrEmpty()) save(CaptionTrack(r.key, r.len, r.cues.filter { it.t.isNotBlank() && it.e > it.s }.sortedBy { it.s }.take(8000), r.heard.filter { it.size == 2 }))
        }
        return CaptionsResponse(want)
    }
    @Synchronized fun save(t: CaptionTrack) {
        val f = file(t.key) ?: return
        try {
            JsonFile(f, CaptionTrack.serializer()).write(t)
            val all = f.parentFile?.listFiles().orEmpty()
            if (all.size > KEEP) all.sortedBy { it.lastModified() }.take(all.size - KEEP).forEach { it.delete() }
        } catch (e: java.io.IOException) { FavLog.w("captions not saved: ${e.javaClass.simpleName}") }
    }
}
