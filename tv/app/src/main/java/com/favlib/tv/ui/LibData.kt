package com.favlib.tv.ui

import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.produceState
import com.favlib.tv.data.Graph
import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import com.favlib.tv.ui.components.Fmt
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Lookups shared by every screen, built once per snapshot (off the main thread). */
class LibIndex(val snap: LibrarySnapshot) {
    val today: String = Fmt.today()
    val byId: Map<String, Performer> = snap.performers.associateBy { it.id }
    val worksBy: Map<String, List<Work>> = run {
        val m = HashMap<String, MutableList<Work>>()
        for (w in snap.works) for (id in w.who) m.getOrPut(id) { ArrayList() }.add(w)
        m
    }

    fun upcoming(w: Work): Boolean = w.upc || (w.date.isNotEmpty() && w.date > today)
    fun released(w: Work): Boolean = !upcoming(w)
    fun worksOf(id: String): List<Work> = worksBy[id] ?: emptyList()

    /** Highest rating among the work's performers. */
    fun bestRating(w: Work): Double = w.who.maxOfOrNull { byId[it]?.rating ?: 0.0 } ?: 0.0
}

object LibCache {
    // the phone's library and the one with the site works ([rememberWorks]) take turns from screen to screen
    @Volatile private var last: List<LibIndex> = emptyList()

    fun of(s: LibrarySnapshot): LibIndex {
        val today = Fmt.today()
        last.firstOrNull { it.snap === s && it.today == today }?.let { return it }
        return LibIndex(s).also { n -> last = listOf(n) + last.filter { it.snap === Graph.library.snapshot.value || it.snap === com.favlib.tv.sites.SiteWorks.full.value }.take(1) }
    }
}

@Composable
fun rememberSnapshot(): State<LibrarySnapshot> = Graph.library.snapshot.collectAsState()
/** With what he watched on sites behind the phone's works: for the screens about what he has seen and rated. */
@Composable
fun rememberWorks(): State<LibrarySnapshot> = com.favlib.tv.sites.SiteWorks.full.collectAsState()

/**
 * Computes a value from the library on Dispatchers.Default; null until the first result.
 * The previous value stays visible while a new snapshot is processed (no flicker).
 */
@Composable
fun <T> rememberDerived(snap: LibrarySnapshot, vararg keys: Any?, compute: (LibIndex) -> T): State<T?> {
    val all: Array<Any?> = Array(keys.size + 1) { i -> if (i == 0) snap else keys[i - 1] }
    return produceState<T?>(null, *all) {
        value = withContext(Dispatchers.Default) { compute(LibCache.of(snap)) }
    }
}
