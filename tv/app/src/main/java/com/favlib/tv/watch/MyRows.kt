package com.favlib.tv.watch

import android.content.Context
import android.content.SharedPreferences
import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.Performer
import com.favlib.tv.data.SmartLists
import com.favlib.tv.data.Work
import com.favlib.tv.ui.minutes
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.json.Json
import java.time.LocalDate

enum class RowKind(val id: String, val title: String) {
    PERFORMER("performer", "ممثلة"), STUDIO("studio", "استديو"), SMART("smart", "قائمة"), TAG("tag", "وسم"), VIEW("view", "عرض محفوظ");
    companion object { fun of(id: String) = entries.firstOrNull { it.id == id } }
}

/** A row he pinned. [ref]: performer id, studio or tag name, list id, saved view's name. */
@Serializable
data class MyRow(val kind: String, val ref: String, val title: String = "", val home: Boolean = true, val watch: Boolean = true) {
    val id: String get() = "$kind:$ref"
}

/** What a row shows now: works, or performers for a list of performers. */
class RowContent(val row: MyRow, val title: String, val works: List<Work> = emptyList(), val people: List<Performer> = emptyList()) {
    val isEmpty get() = works.isEmpty() && people.isEmpty()
}

/** «صفوفي»: rows of his choice on the home page and at the top of «لك». Kept on this TV (and in its backup). */
object MyRows {
    const val MAX = 12
    const val PER_ROW = 24
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private val ser = ListSerializer(MyRow.serializer())
    private var sp: SharedPreferences? = null
    private val _rows = MutableStateFlow<List<MyRow>>(emptyList())
    val rows: StateFlow<List<MyRow>> = _rows

    fun attach(ctx: Context) {
        if (sp != null) return
        sp = ctx.applicationContext.getSharedPreferences("my_rows", Context.MODE_PRIVATE)
        _rows.value = decode(sp?.getString("rows", null))
    }
    internal fun decode(s: String?): List<MyRow> =
        if (s.isNullOrBlank()) emptyList() else runCatching { json.decodeFromString(ser, s) }.getOrDefault(emptyList())
            .filter { RowKind.of(it.kind) != null && it.ref.isNotBlank() }.distinctBy { it.id }.take(MAX)

    internal fun export(): String = json.encodeToString(ser, _rows.value)
    internal fun import(s: String) { val l = decode(s); if (l.isNotEmpty()) set((l + _rows.value).distinctBy { it.id }.take(MAX)) }

    private fun set(l: List<MyRow>) { _rows.value = l; sp?.edit()?.putString("rows", json.encodeToString(ser, l))?.apply() }

    fun has(id: String) = _rows.value.any { it.id == id }
    /** false = there are already [MAX]. */
    fun add(r: MyRow): Boolean { if (has(r.id)) return true; if (_rows.value.size >= MAX) return false; set(_rows.value + r); return true }
    fun remove(id: String) = set(_rows.value.filterNot { it.id == id })
    fun toggle(r: MyRow): Boolean = if (has(r.id)) { remove(r.id); true } else add(r)
    fun update(r: MyRow) = set(_rows.value.map { if (it.id == r.id) r else it })
    fun move(id: String, by: Int) = set(moved(_rows.value, id, by))
    internal fun moved(l: List<MyRow>, id: String, by: Int): List<MyRow> {
        val i = l.indexOfFirst { it.id == id }
        val to = (i + by).coerceIn(0, l.lastIndex.coerceAtLeast(0))
        return if (i < 0 || i == to) l else l.toMutableList().apply { add(to, removeAt(i)) }
    }

    /**
     * What each row shows (pure, off the main thread): released works, the unseen ones first, newest first; a list keeps his
     * own order. [ignored]: works and performers he doesn't want suggested ([Ignored]) — a list of his is not a suggestion.
     */
    fun fill(rows: List<MyRow>, lib: LibrarySnapshot, views: List<SavedView>, ignored: Set<String>, today: LocalDate): List<RowContent> {
        val day = today.toString()
        val adults = lib.performers.filter { !isMinorBirth(it.birth, today) }.associateBy { it.id }
        val works = lib.works.filter { w -> w.who.isNotEmpty() && w.who.all { it in adults } }
        val byKey = works.associateBy { it.key }
        fun open(l: List<Work>) = l.filter { !it.upc && (it.date.isEmpty() || it.date <= day) && !Ignored.work(it, ignored) }
        fun pick(l: List<Work>) = open(l).sortedWith(compareBy<Work> { it.seen }.thenByDescending { it.date }).take(PER_ROW)
        return rows.map { r ->
            when (RowKind.of(r.kind)) {
                RowKind.PERFORMER -> RowContent(r, adults[r.ref]?.name ?: r.title, pick(works.filter { r.ref in it.who }))
                RowKind.STUDIO -> { val k = normTitle(r.ref); RowContent(r, "من ${r.ref}", pick(works.filter { normTitle(it.s) == k })) }
                RowKind.TAG -> { val k = normTitle(r.ref); RowContent(r, "#${r.ref}", pick(works.filter { w -> w.tg.any { normTitle(it) == k } })) }
                RowKind.SMART -> {
                    val l = SmartLists.find(lib, r.ref)
                    if (l == null) RowContent(r, r.title) else if (l.people) RowContent(r, l.name, people = l.ids.mapNotNull { adults[it] }.take(PER_ROW))
                    else RowContent(r, l.name, l.ids.mapNotNull { byKey[it] }.take(PER_ROW))
                }
                RowKind.VIEW -> {
                    val v = views.firstOrNull { it.name == r.ref }
                    RowContent(r, r.ref, if (v == null) emptyList() else {
                        val births = adults.mapValues { it.value.birth }
                        val cards = open(works.filter { v.tab != BrowseTab.Duos.id || it.who.size > 1 }).sortedByDescending { it.date }.map(::entry)
                        Browse.apply(cards, v.filter, today, PER_ROW, births).mapNotNull { e -> byKey[e.workKey] }
                    })
                }
                null -> RowContent(r, r.title)
            }
        }
    }
    /** A library work as the browser's filters see it. */
    private fun entry(w: Work) = BrowseEntry(
        id = "w:" + w.key, title = w.t, date = w.date, exactDate = w.d.takeIf { it.length == 10 }.orEmpty(), durSec = w.minutes * 60, performerIds = w.who, studio = w.s, tags = w.tg,
        rating = w.r.toDouble(), seen = w.seen, queued = w.q, sources = setOf(BrowseSrc.LIBRARY), workKey = w.key,
    )
}

/** «لا تقترح لي هذا»: keys and what they cover (tv/SYNC.md v3 `ignored`). Pure. */
object Ignored {
    fun workKey(key: String) = "w:$key"
    fun performerKey(id: String) = "p:$id"
    fun suggestionKey(id: String) = "s:$id"

    /** Itself, or everybody in it is unwanted (one he still wants keeps it). */
    fun work(w: Work, off: Set<String>): Boolean = off.isNotEmpty() && ("w:" + w.key in off || people(w.who, off))
    fun people(who: List<String>, off: Set<String>): Boolean = who.isNotEmpty() && who.all { "p:$it" in off }

    /** A card of the watch section: its library work, the work a site video is, else the card itself. */
    fun key(e: BrowseEntry): String = (e.workKey ?: e.link)?.let { "w:$it" } ?: "w:" + (e.itemKey ?: e.id)
    fun entry(e: BrowseEntry, off: Set<String>): Boolean = off.isNotEmpty() && (key(e) in off || people(e.performerIds, off))
}
