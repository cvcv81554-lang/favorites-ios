package com.favlib.tv.player

import com.favlib.tv.data.DebouncedSaver
import com.favlib.tv.data.JsonFile
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import java.io.File
import kotlin.math.abs

/** «يبدأ من مكانك المعتاد»: where he lands when he skips the start. The same rules and tests as FavCore `UsualStart.swift`. Pure. */
object UsualRules {
    const val KEEP = 8
    const val NEED = 4
    const val NEAR = 12
    /** A shorter video starts at its start. */
    const val MIN_LENGTH = 600.0

    fun site(id: String?): String? = id?.takeIf { it.isNotEmpty() }?.let { "s:$it" }
    fun studio(name: String): String? = name.lowercase().filter { it.isLetterOrDigit() }.takeIf { it.isNotEmpty() }?.let { "t:$it" }

    fun note(m: Map<String, List<Int>>, keys: List<String>, sec: Int): Map<String, List<Int>> {
        val out = LinkedHashMap(m)
        for (k in keys) out[k] = (out[k].orEmpty() + sec.coerceIn(0, 600)).takeLast(KEEP)
        if (out.size > 300) out.keys.sorted().firstOrNull { it !in keys }?.let { out.remove(it) }
        return out
    }
    /** At least four of the last six close together. */
    fun place(l: List<Int>): Int? {
        val hit = l.takeLast(6).filter { it > 0 }.sorted()
        if (hit.size < NEED) return null
        val mid = hit[hit.size / 2]
        return mid.takeIf { hit.count { x -> abs(x - mid) <= NEAR } >= NEED }
    }
    fun start(m: Map<String, List<Int>>, keys: List<String>, length: Double): Int? = keys.firstNotNullOfOrNull { place(m[it].orEmpty()) }?.takeIf { length >= MIN_LENGTH && it < length / 4 }
}

/** Watches the start of a video: where he settles after skipping. [tick] about once a second while it plays. */
class StartWatch(at: Double, private val usual: Boolean) {
    private var last = at
    private var calm = 0
    private var landed: Double? = null
    private var done = false

    /** The place, once, when he has settled (0 = from the start); null = nothing (yet). */
    fun tick(t: Double): Int? {
        if (done) return null
        val d = t - last
        last = t
        if (d > 5 || d < -2) { landed = t; calm = 0; return null }
        if (++calm < 20) return null
        done = true
        val l = landed ?: return if (usual) null else 0
        return if (l < 8 || l > 300) 0 else Math.round(l).toInt()
    }
}

/** His usual places on this TV. */
object UsualStarts {
    @Volatile private var all: Map<String, List<Int>> = emptyMap()
    private var saver: DebouncedSaver? = null

    fun init(dir: File) {
        if (saver != null) return
        val f = JsonFile(File(dir, "usual_start.json"), MapSerializer(String.serializer(), ListSerializer(Int.serializer())))
        f.read()?.let { all = it }
        saver = DebouncedSaver(CoroutineScope(SupervisorJob() + Dispatchers.IO), 1_000, "usual_start.json") { f.write(all) }
    }
    private fun keys(site: String?, studio: String) = listOfNotNull(UsualRules.studio(studio), UsualRules.site(site))
    /** Seconds, 0 = from the start. */
    fun start(site: String? = null, studio: String = "", length: Double): Int = UsualRules.start(all, keys(site, studio), length) ?: 0
    fun note(site: String? = null, studio: String = "", sec: Int) {
        val k = keys(site, studio)
        if (k.isNotEmpty()) { all = UsualRules.note(all, k, sec); saver?.schedule() }
    }
}
