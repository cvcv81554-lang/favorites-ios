package com.favlib.tv.sites

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.io.File

/** A site video kept by the owner or by the daily row: enough to show and play it later. */
@Serializable
data class KeptHit(val site: String, val title: String, val page: String, val thumb: String = "", val dur: Int = 0, val q: Int = 0,
                   val who: List<String> = emptyList(), val at: Long = 0) {
    fun hit(): SiteHit? = Sites.byId(site)?.let { SiteHit(it, title, page, thumb, dur, q = q) }
}
fun SiteHit.keep(who: List<String>) = KeptHit(site.id, title, page, thumb, durSec, q, who, System.currentTimeMillis())

/** «للمشاهدة»، «شفته»، «أخفه»، «مو لها» for site videos. On this TV only (the phone has no such list). */
object SiteMarks {
    @Serializable
    data class State(val saved: List<KeptHit> = emptyList(), val seen: Set<String> = emptySet(), val hidden: Set<String> = emptySet(),
                     /** "performer id|page" */ val notHer: Set<String> = emptySet())
    private val json = Json { ignoreUnknownKeys = true }
    private val _state = MutableStateFlow(State())
    val state: StateFlow<State> = _state
    private var file: File? = null

    @Synchronized internal fun init(dir: File) {
        if (file != null) return
        val f = File(dir, "site_marks.json")
        file = f
        if (f.isFile) runCatching { _state.value = json.decodeFromString(State.serializer(), f.readText()) }
    }
    @Synchronized private fun set(s: State) {
        _state.value = s
        val f = file ?: return
        runCatching {
            val tmp = File(f.path + ".tmp")
            tmp.writeText(json.encodeToString(State.serializer(), s))
            if (!tmp.renameTo(f)) { f.delete(); tmp.renameTo(f) }
        }
    }
    private fun pages(h: SiteHit) = listOf(h.page) + h.others.map { it.page }
    private fun Set<String>.cap() = if (size > 8_000) drop(size - 8_000).toSet() else this

    fun isSaved(page: String) = _state.value.saved.any { it.page == page }
    fun toggleSaved(h: SiteHit, who: List<String>) {
        val s = _state.value
        set(s.copy(saved = if (isSaved(h.page)) s.saved.filterNot { it.page == h.page } else (listOf(h.keep(who)) + s.saved).take(500)))
    }
    /** The copies on other sites are the same video. */
    fun setSeen(h: SiteHit, on: Boolean) { val s = _state.value; set(s.copy(seen = if (on) (s.seen + pages(h)).cap() else s.seen - pages(h).toSet())) }
    fun seen(page: String) { if (page !in _state.value.seen) set(_state.value.let { it.copy(seen = (it.seen + page).cap()) }) }
    fun hide(h: SiteHit) { val s = _state.value; set(s.copy(hidden = (s.hidden + pages(h)).cap(), saved = s.saved.filterNot { it.page in pages(h) })) }
    fun notHer(h: SiteHit, pid: String) { val s = _state.value; set(s.copy(notHer = (s.notHer + pages(h).map { "$pid|$it" }).cap())) }
    fun showHidden() { val s = _state.value; set(s.copy(hidden = emptySet(), notHer = emptySet())) }
}
