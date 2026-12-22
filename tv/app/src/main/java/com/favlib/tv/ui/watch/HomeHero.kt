package com.favlib.tv.ui.watch

import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.data.WatchItem
import com.favlib.tv.data.Work
import com.favlib.tv.ui.clips.BlurredBackdrop
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.watch.httpsRef
import kotlinx.coroutines.delay

// Watch home header: the focused card's poster, blurred and darkened, with its title and performers.
// One element; it changes ~250 ms after focus settles and crossfades.

/** What the header shows for a focused card. */
@Immutable
data class Hero(val key: String, val title: String, val meta: String, val image: String, val why: String = "") {
    companion object {
        fun of(item: WatchItem) = Hero(
            "i:" + item.key,
            item.title,
            Fmt.meta(isolate(performerNames(item)), item.date),
            httpsRef(item.poster),
        )

        fun of(w: Work, why: String = "") = Hero(
            "w:" + w.key + "|" + why,
            w.t.ifEmpty { "بدون عنوان" },
            Fmt.meta(isolate(workNames(w)), w.s, Fmt.workDate(w)),
            w.p,
            why,
        )

        /** A pair card: both names, how many works together, the newest work's poster. */
        fun pair(a: String, b: String, works: List<Work>) = Hero(
            "d:$a|$b",
            Fmt.iso(a) + " و " + Fmt.iso(b),
            Fmt.works(works.size) + " مع بعض",
            works.firstOrNull()?.p ?: "",
        )

        private fun workNames(w: Work): String =
            w.who.take(2).mapNotNull { id -> try { Graph.library.performer(id)?.name } catch (e: Exception) { null } }.joinToString(" · ")
    }
}

/**
 * Focus sink of the watch home. Cards write [target] on focus (a cheap write: only [HeroDebounce] reads it);
 * the header reads [shown].
 */
@Stable
class HeroState {
    var target by mutableStateOf<Hero?>(null)
        private set
    var shown by mutableStateOf<Hero?>(null)
        internal set

    fun show(h: Hero) { if (h.key != target?.key) target = h }

    /** First content before anything has focus (does not replace a real focus). */
    fun seed(h: Hero) { if (target == null) target = h }
}

/** Provided by the watch home only; cards elsewhere see null and report nothing. */
val LocalHero = staticCompositionLocalOf<HeroState?> { null }

/** Copies [HeroState.target] to [HeroState.shown] once focus rests for 250 ms (no flicker while scrolling a row). */
@Composable
fun HeroDebounce(state: HeroState) {
    val t = state.target
    LaunchedEffect(t) {
        if (t == null) return@LaunchedEffect
        if (state.shown != null) delay(250)
        state.shown = t
    }
}

/** Blurred, darkened poster of the shown card, fading into the page colour at the bottom. */
@Composable
fun HeroBackdrop(state: HeroState, modifier: Modifier = Modifier) {
    val ref = state.shown?.image.orEmpty()
    Box(modifier) {
        Crossfade(targetState = ref, modifier = Modifier.fillMaxSize(), animationSpec = tween(450), label = "heroImage") { r ->
            Box(Modifier.fillMaxSize()) { BlurredBackdrop(r, dim = 0.5f) }
        }
        Box(Modifier.fillMaxSize().background(Brush.verticalGradient(listOf(Fav.bg.copy(alpha = 0.2f), Fav.bg))))
    }
}

/** Title and performers of the shown card; fixed height so nothing below moves. */
@Composable
fun HeroInfo(state: HeroState, modifier: Modifier = Modifier) {
    Box(modifier.height(86.dp)) {
        Crossfade(targetState = state.shown, animationSpec = tween(300), label = "heroText") { h ->
            if (h != null) {
                Column {
                    Text(h.title, style = MaterialTheme.typography.headlineSmall, color = Fav.text, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    if (h.meta.isNotEmpty()) {
                        Text(h.meta, style = MaterialTheme.typography.bodyLarge, color = Fav.gold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    if (h.why.isNotEmpty()) {
                        Text("ليش طلع لك: " + h.why, style = MaterialTheme.typography.bodyMedium, color = Fav.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                }
            }
        }
    }
}
