package com.favlib.tv.clips

import com.favlib.tv.data.DebouncedSaver
import com.favlib.tv.data.Graph
import com.favlib.tv.data.JsonFile
import com.favlib.tv.data.LibrarySnapshot
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.serialization.Serializable
import java.io.File
import kotlin.math.abs
import kotlin.math.pow

/** What he told the clips without a word, as on the phone (FavCore `viewSignal`, `decayReels`). Pure (ClipSignsTest). */
object ClipSigns {
    /** Performer id → −2…2, and the day the last fading was done. */
    @Serializable
    data class State(val aff: Map<String, Double> = emptyMap(), val day: Long = 0)

    /** A clip seen again is the strongest sign; seconds keep a long look at a long video from counting as a skip. */
    fun view(frac: Double, secs: Double): Double {
        if (frac < 0.15 && secs < 5) return -0.35
        val part = when { frac >= 1.8 -> 1.0; frac >= 1.0 -> 0.6; frac >= 0.9 -> 0.5; frac >= 0.5 -> 0.2; else -> 0.0 }
        val time = when { secs >= 180 -> 0.6; secs >= 60 -> 0.4; secs >= 20 -> 0.15; else -> 0.0 }
        return maxOf(part, time)
    }

    fun fade(s: State, today: Long): State {
        if (s.day == 0L || today <= s.day) return if (s.day == 0L) s.copy(day = today) else s
        val f = 0.985.pow((today - s.day).toDouble())
        return State(s.aff.mapValues { it.value * f }.filterValues { abs(it) >= 0.02 }, today)
    }

    fun add(s: State, who: List<String>, sign: Double, today: Long): State {
        val f = fade(s, today)
        return if (sign == 0.0 || who.isEmpty()) f else f.copy(aff = f.aff + who.associateWith { ((f.aff[it] ?: 0.0) * 0.97 + sign).coerceIn(-2.0, 2.0) })
    }
}

/** The signs of the clips seen on this TV. The phone keeps its own: they are not sent, so none is counted twice. */
object ClipTaste {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    @Volatile private var state = ClipSigns.State()
    private var file: JsonFile<ClipSigns.State>? = null
    private var saver: DebouncedSaver? = null

    @Synchronized fun init(dir: File) {
        if (file != null) return
        val f = JsonFile(File(dir, "clip_taste.json"), ClipSigns.State.serializer())
        file = f
        f.read()?.let { state = it }
        saver = DebouncedSaver(scope, 2_000, "clip_taste.json") { f.write(state) }
    }

    fun signs(): Map<String, Double> = ClipSigns.fade(state, today()).aff

    @Synchronized fun seen(who: List<String>, frac: Double, secs: Double) = add(who, ClipSigns.view(frac, secs))
    /** He opened the whole video from a clip. */
    @Synchronized fun opened(who: List<String>) = add(who, 0.7)

    private fun add(who: List<String>, sign: Double) {
        val s = ClipSigns.add(state, who, sign, today())
        if (s != state) { state = s; saver?.schedule() }
    }
    private fun today() = System.currentTimeMillis() / 86_400_000L

    /** For [com.favlib.tv.sites.Taste]: likes and saves (they come from the phone too) and the signs of this TV, small. */
    fun forWatch(lib: LibrarySnapshot): Map<String, Double> {
        val repo = runCatching { Graph.clips }.getOrNull() ?: return OneTaste.clips(signs())
        val liked = ClipFeed.affinity(ClipFeed.merged(lib.works, repo.phoneClips.value), repo.marks.value)
        return OneTaste.clips(sum(liked, signs()))
    }
    fun sum(a: Map<String, Double>, b: Map<String, Double>): Map<String, Double> = (a.keys + b.keys).associateWith { ((a[it] ?: 0.0) + (b[it] ?: 0.0)).coerceIn(-2.0, 2.0) }
}
