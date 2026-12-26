package com.favlib.tv.watch

/** Card id, and the ids of its copies on other sites → its place in the list. */
private fun places(l: List<BrowseEntry>): Map<String, Int> {
    val at = HashMap<String, Int>()
    l.forEachIndexed { i, e -> e.siteHit?.others?.forEach { at.putIfAbsent("site:" + it.page, i) } }
    l.forEachIndexed { i, e -> at[e.id] = i }
    return at
}

/**
 * [new] with the cards of [old] in their places and what came since after them. A video now listed under another site's copy
 * keeps its card's id, so the focus stays on it. [all]: everything there is before the kind and the filters; a card that no
 * longer fits them stays, with its new data. One that is gone from everywhere (hidden, or not her after all) gives its place
 * to the first new one; without a new one the rest close up. Same as FavCore `WatchBrowse.keepPlaces`.
 */
internal fun keepPlaces(old: List<BrowseEntry>, new: List<BrowseEntry>, all: List<BrowseEntry> = emptyList(), hidden: Set<String> = emptySet()): List<BrowseEntry> {
    val at = places(new)
    val rest by lazy(LazyThreadSafetyMode.NONE) { places(all) }
    val used = HashSet<Int>()
    val ids = HashSet<String>()
    val slots = ArrayList<BrowseEntry?>(new.size)
    fun BrowseEntry.named(id: String) = if (this.id == id) this else copy(id = id)
    for (o in old) {
        if (!ids.add(o.id)) continue
        val i = at[o.id]
        val kept = when {
            i != null && used.add(i) -> new[i].named(o.id)
            i != null -> o.takeIf { it.page !in hidden }   // two cards he saw are one video now: both stay until he re-sorts
            else -> rest[o.id]?.let { all[it].named(o.id) }
        }
        if (kept == null) ids.remove(o.id)
        slots += kept
    }
    val late = new.filterIndexed { i, e -> i !in used && e.id !in ids }.iterator()
    val out = ArrayList<BrowseEntry>(new.size)
    for (s in slots) { if (s != null) out += s else if (late.hasNext()) out += late.next() }
    while (late.hasNext()) out += late.next()
    return out.distinctBy { it.id }
}

/** The rule of every list he looks through: what he has seen never moves, new things come after it, until he asks for a new order. */
class ListHold {
    var shown: List<BrowseEntry> = emptyList()
        private set
    /** How many arrived since whose best place is above what he saw («نتايج جديدة»). 0 = a new order would change nothing worth it. */
    var fresh = 0
        private set
    private var seen: Set<String> = emptySet()

    /** [new]: the best order now. [moving]: he is, or was, among the cards. */
    fun take(new: List<BrowseEntry>, moving: Boolean, all: List<BrowseEntry> = emptyList(), hidden: Set<String> = emptySet()): List<BrowseEntry> {
        if (!moving || shown.isEmpty()) {
            shown = new; fresh = 0; seen = new.mapTo(HashSet()) { it.id }
        } else {
            shown = keepPlaces(shown, new, all, hidden)
            val last = new.indexOfLast { it.id in seen }
            fresh = new.asSequence().take(maxOf(last, 0)).count { it.id !in seen }
        }
        return shown
    }
}

object Steady {
    /** [new] in the order of [old]; what is new comes last, what is gone goes. */
    fun <T, K> order(old: List<T>, new: List<T>, key: (T) -> K): List<T> {
        if (old.isEmpty()) return new
        val by = LinkedHashMap<K, T>()
        for (x in new) by.putIfAbsent(key(x), x)
        val out = ArrayList<T>(new.size)
        for (o in old) by.remove(key(o))?.let { out += it }
        out += by.values
        return out
    }
}
