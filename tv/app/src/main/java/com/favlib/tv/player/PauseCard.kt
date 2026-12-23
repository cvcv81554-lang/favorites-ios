package com.favlib.tv.player

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.MediaCard
import com.favlib.tv.ui.components.PerformerCard
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.Radius
import com.favlib.tv.watch.httpsRef
import com.favlib.tv.watch.isMinorBirth
import kotlinx.coroutines.delay
import java.time.LocalDate

/** Another video on the pause screen. */
internal class PauseMore(val id: String, val image: String, val title: String, val meta: List<String>, val open: () -> Unit)

/** What the pause screen says about the video. */
internal class PauseInfo(val title: String, val line: String, val poster: String, val people: List<Performer>, val more: List<PauseMore>)

/** What stands on the pause screen. Pure (PlayToolsTest). */
internal object PauseRules {
    const val AFTER_MS = 6_000L
    const val MORE = 5

    /** Performers of the video that may be shown: in his library, confirmed adults. */
    fun people(ids: List<String>, lib: LibrarySnapshot, today: LocalDate): List<Performer> {
        val by = lib.performers.associateBy { it.id }
        return ids.distinct().mapNotNull { by[it] }.filter { !isMinorBirth(it.birth, today) }.take(4)
    }

    /** Other works of the same performers: out already, the ones he hasn't seen first, the best rated and the newest; turn about between them. */
    fun works(ids: List<String>, notKey: String?, lib: LibrarySnapshot, today: LocalDate, max: Int = MORE): List<Work> {
        val adults = lib.performers.filter { !isMinorBirth(it.birth, today) }.mapTo(HashSet()) { it.id }
        val day = today.toString()
        val lanes = ids.distinct().filter { it in adults }.map { id ->
            lib.works.filter { w -> id in w.who && w.who.all { it in adults } && w.key != notKey && !w.upc && (w.date.isEmpty() || w.date <= day) }
                .sortedWith(compareBy<Work> { it.seen }.thenByDescending { it.fav }.thenByDescending { it.r }.thenByDescending { it.date })
        }
        val out = LinkedHashMap<String, Work>()
        var i = 0
        while (out.size < max && lanes.any { i < it.size }) { for (l in lanes) l.getOrNull(i)?.let { if (out.size < max) out.putIfAbsent(it.key, it) }; i++ }
        return out.values.toList()
    }
}

/** true once the video has been paused for a few seconds with nothing else up; [quiet] = something else owns the screen. */
@Composable
internal fun rememberPauseUp(paused: Boolean, quiet: Boolean, touched: Any?): Pair<Boolean, () -> Unit> {
    var up by remember { mutableStateOf(false) }
    // closed by him: stays closed until the next pause
    var closed by remember { mutableStateOf(false) }
    val free = paused && !quiet && !Blackout.on && !StillWatching.asking
    LaunchedEffect(paused) { if (!paused) closed = false }
    LaunchedEffect(free, closed, if (up) null else touched) {
        if (!free || closed) { up = false; return@LaunchedEffect }
        if (up) return@LaunchedEffect
        delay(PauseRules.AFTER_MS)
        up = true
    }
    return (up && free && !closed) to { closed = true; up = false }
}

/** Quietly over the stopped picture: what it is, who is in it, and a few more of hers. OK on the first button goes on. */
@Composable
internal fun BoxScope.PauseCard(info: PauseInfo, clock: String, onPlay: () -> Unit, onPerson: (Performer) -> Unit) {
    val first = remember { FocusRequester() }
    LaunchedEffect(Unit) { delay(60); first.tryFocus() }
    Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Color.Transparent, Color(0xB3000000), Color(0xF2000000)))))
    Column(Modifier.align(Alignment.BottomCenter).fillMaxWidth().padding(bottom = 27.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Row(Modifier.padding(horizontal = 48.dp), verticalAlignment = Alignment.Bottom) {
            if (info.poster.isNotEmpty()) {
                FavImage(httpsRef(info.poster), 176.dp, 99.dp, Modifier.width(176.dp).height(99.dp).clip(Radius.card))
                Spacer(Modifier.width(18.dp))
            }
            Column(Modifier.weight(1f)) {
                Text(info.title, style = MaterialTheme.typography.headlineSmall, color = Fav.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
                if (info.line.isNotEmpty()) Text(info.line, style = MaterialTheme.typography.bodyMedium, color = Fav.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(clock, style = MaterialTheme.typography.bodyMedium, color = Fav.gold)
            }
        }
        LazyRow(contentPadding = PaddingValues(horizontal = 48.dp, vertical = 10.dp), horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
            item(key = "play") { FavButton("كمّل", onPlay, Modifier.focusRequester(first), icon = Icons.Filled.PlayArrow, primary = true) }
            items(info.people, key = { "p:" + it.id }) { p -> PerformerCard(p, { onPerson(p) }, width = 92.dp) }
            items(info.more, key = { "m:" + it.id }) { m -> MediaCard(m.image, m.title, m.meta, m.open, width = 196.dp) }
        }
    }
}
