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

/** The captions of one video. The same rules as FavCore/Captions.swift. */
@Serializable
data class CaptionTrack(val key: String = "", val len: Double = 0.0, val cues: List<CaptionCue> = emptyList(), val heard: List<List<Double>> = emptyList()) {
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
    fun heardAt(t: Double) = heard.any { it.size == 2 && t >= it[0] - 0.5 && t < it[1] }
}

/** v7: what the phone is asked to make captions for. */
@Serializable
data class CaptionWant(val key: String, val url: String, val headers: Map<String, String>? = null, val len: Double, val pos: Double = 0.0, val home: String = "")

@Serializable
data class CaptionsRequest(val key: String = "", val len: Double = 0.0, val cues: List<CaptionCue> = emptyList(), val heard: List<List<Double>> = emptyList(), val status: String = "", val done: Boolean = false)

@Serializable
data class CaptionsResponse(val want: CaptionWant? = null)

/** Captions on this TV: the ones that came are kept here, so a video he saw with them has them without the phone. */
object Captions {
    private const val KEEP = 200
    /** Set by the player that is up while captions are on and this video lacks some. */
    @Volatile var want: CaptionWant? = null
    var track by mutableStateOf<CaptionTrack?>(null); private set
    var status by mutableStateOf(""); private set
    /** The phone has answered for this video. */
    var answered by mutableStateOf(false); private set
    @Volatile private var dir: File? = null

    fun attach(ctx: Context) { if (dir == null) dir = File(ctx.applicationContext.filesDir, "captions2") }   // 2: the better ear (Dec 2026), older lines are made again

    private fun file(key: String): File? = dir?.let { d ->
        File(d, MessageDigest.getInstance("SHA-256").digest(key.toByteArray()).take(12).joinToString("") { "%02x".format(java.util.Locale.US, it) } + ".json")
    }
    /** What is kept of this video. Not on the main thread. */
    fun read(key: String, len: Double): CaptionTrack? = file(key)?.let { JsonFile(it, CaptionTrack.serializer()).read() }?.takeIf { it.fits(key, len) }
    fun open(t: CaptionTrack?) { track = t; status = ""; answered = false }
    /** Made here ([com.favlib.tv.player.CaptionMaker]). Any thread but main: it saves. */
    fun add(new: List<CaptionCue>, a: Double, b: Double) { val t = track?.plus(new, a, b) ?: return; track = t; save(t) }
    fun say(text: String) { status = text; answered = true }
    fun begin(key: String, len: Double) { if (track?.fits(key, len) != true) track = CaptionTrack(key, len) }
    fun close() { want = null; track = null; status = ""; answered = false }

    /** From the phone, on a server thread. The answer: what the TV wants now. */
    fun receive(r: CaptionsRequest): CaptionsResponse {
        val w = want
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
            save(CaptionTrack(r.key, r.len, r.cues.filter { it.t.isNotBlank() && it.e > it.s }.sortedBy { it.s }.take(8000), r.heard.filter { it.size == 2 }))
        }
        return CaptionsResponse(want)
    }
    private fun save(t: CaptionTrack) {
        val f = file(t.key) ?: return
        try {
            JsonFile(f, CaptionTrack.serializer()).write(t)
            val all = f.parentFile?.listFiles().orEmpty()
            if (all.size > KEEP) all.sortedBy { it.lastModified() }.take(all.size - KEEP).forEach { it.delete() }
        } catch (e: java.io.IOException) { FavLog.w("captions not saved: ${e.javaClass.simpleName}") }
    }
}
