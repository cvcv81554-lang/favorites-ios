package com.favlib.tv.ui.screens

import android.widget.Toast
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Text
import com.favlib.tv.data.EditLogic
import com.favlib.tv.data.Fx
import com.favlib.tv.data.FxRules
import com.favlib.tv.data.Graph
import com.favlib.tv.data.Moments
import com.favlib.tv.player.PlayRequest
import com.favlib.tv.data.Strong
import com.favlib.tv.data.TakeRules
import com.favlib.tv.data.Takes
import com.favlib.tv.data.Work
import com.favlib.tv.player.StartAt
import com.favlib.tv.sites.SitePlay
import com.favlib.tv.sites.SiteWorks
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.ScreenTitle
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.lock.PinStore
import com.favlib.tv.ui.lock.PinVerifyDialog
import com.favlib.tv.ui.lock.Private
import com.favlib.tv.ui.menus.RateDialog
import com.favlib.tv.ui.menus.RateLines
import com.favlib.tv.ui.menus.RateOn
import com.favlib.tv.ui.menus.RatePlace
import com.favlib.tv.ui.menus.seenLabel
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.watch.WatchCache
import com.favlib.tv.watch.httpsRef
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

// What follows from his takes (data/Takes.kt): the lean of the suggestions, «قيّم القديم», «لسا على رأيك؟», and «لحظة النهاية».

internal fun takeRows(works: List<Work>): List<TakeRules.Row> = works.map { TakeRules.Row(it, RateOn.keysOf(it)) }

/** What the suggestions take from it. */
class Lean(val redo: List<String> = emptyList(), val never: Set<String> = emptySet(), val extra: Map<String, Double> = emptyMap())
private var lastLean = Lean()

/** Read once a visit, off the main thread: a shelf does not change under him because he answered a question. Until then the one before. */
@Composable
internal fun rememberLean(visit: Int): Lean {
    val out by produceState(lastLean, visit) {
        value = withContext(Dispatchers.Default) {
            val m = Takes.all.value; val on = Fx.on.value; val marks = if (on) Fx.all.value else emptyMap()
            if (m.isEmpty() && marks.isEmpty()) return@withContext Lean()
            val works = SiteWorks.full.value.works
            val rows = takeRows(works); val plays = Moments.plays.value; val keys = rows.associate { it.w.key to it.keys }
            fun last(w: Work): Long = maxOf(if (w.wd.isNotEmpty()) EditLogic.noon(w.wd) else 0L,
                keys[w.key].orEmpty().maxOfOrNull { plays[it]?.lastOrNull() ?: 0L } ?: 0L)
            val strong = if (marks.isEmpty()) emptyList() else Strong.of(works, FxRules.rows(works, marks, SiteWorks::linked), rows.associate { it.w.key to TakeRules.her(m, it.keys) })
            Lean(TakeRules.redoNow(rows, m, ::last, System.currentTimeMillis()).map { it.key }, rows.filter { TakeRules.redo(m, it.keys) == false }.mapTo(HashSet()) { it.w.key }, TakeRules.bonus(rows, m, strong))
        }.also { lastLean = it }
    }
    return out
}

// ── «لحظة النهاية» ──────────────────────────────────────────────────────────────

/** Plays the copy that was playing (else the work's own), from a little before the second he marked. */
internal fun playEnd(nav: AppNav, w: Work, spot: Pair<Int, String>) {
    val at = (spot.first - 5).coerceAtLeast(0).toDouble()
    val page = SitePlay.pageOf(spot.second) ?: w.page.ifEmpty { null }
    if (page != null) { StartAt.ask(page, at); SitePlay.setWho(page, w.who); nav.web(page, w.t); return }
    val item = WatchCache.get(spot.second) ?: Graph.watch.history.value[spot.second]?.item
    if (item != null) { WatchCache.put(item); nav.play(PlayRequest(item.key, startAt = at)) } else nav.work(w.key)
}

/** On the page of a work: only while the private mark is on here. With a PIN it stands on every work he saw, so it tells nothing. */
@Composable
internal fun EndButton(w: Work, nav: AppNav, modifier: Modifier) {
    val on by Fx.on.collectAsState()
    val marks by Fx.all.collectAsState()
    val takes by Takes.all.collectAsState()
    val ctx = LocalContext.current.applicationContext
    var ask by remember { mutableStateOf(false) }
    if (!on || !w.seen) return
    val locked = Private.locked()
    val spot = remember(w.key, marks, takes) { val k = RateOn.keysOf(w); TakeRules.lastSpot(takes, k, FxRules.times(marks, k)) }
    if (if (locked) !FxRules.used(marks) else spot == null) return
    fun go() { if (spot != null) playEnd(nav, w, spot) else Toast.makeText(ctx, "ما فيه لحظة محفوظة هنا", Toast.LENGTH_SHORT).show() }
    FavButton("لحظة النهاية", { if (locked) ask = true else go() }, modifier, icon = Icons.Filled.PlayArrow, brief = true)
    if (ask) PinVerifyDialog(remember { PinStore(ctx) }, "دخّل الرمز", { ask = false }) { ask = false; go() }
}

// ── «قيّم القديم» ───────────────────────────────────────────────────────────────

/** Works he saw and never rated, one after the other. What he rates leaves the line, what he skips goes to its end: he goes on where he stopped. */
@Composable
fun RateOldScreen(nav: AppNav) {
    val line by produceState<List<String>?>(null) { value = withContext(Dispatchers.Default) { TakeRules.unrated(takeRows(SiteWorks.full.value.works), Takes.all.value).map { it.w.key } } }
    var at by rememberSaveable { mutableIntStateOf(0) }
    var done by rememberSaveable { mutableIntStateOf(0) }
    val full by SiteWorks.full.collectAsState()
    val first = remember { FocusRequester() }
    val l = line ?: return
    val w = remember(full, at, l) { l.getOrNull(at)?.let { Graph.library.work(it) } }
    LaunchedEffect(at, w == null) { delay(80); first.tryFocus() }
    if (w == null) {
        if (at < l.size) { LaunchedEffect(at) { at++ }; return }   // gone meanwhile
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            EmptyState(Icons.Filled.CheckCircle, "قيّمت كل اللي شفته", if (done > 0) "قيّمت $done الحين." else "", actionLabel = "رجوع", onAction = { nav.back() }, actionFocus = first)
        }
        return
    }
    val names = w.who.take(3).mapNotNull { Graph.library.performer(it)?.name }.joinToString("، ")
    Column(Modifier.fillMaxSize()) {
        ScreenTitle("قيّم القديم", subtitle = "باقي ${l.size - at}")
        Row(Modifier.fillMaxSize().padding(start = Dims.start, end = Dims.padH, top = 12.dp), horizontalArrangement = Arrangement.spacedBy(32.dp)) {
            Column(Modifier.width(360.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                FavImage(httpsRef(w.p), 360.dp, 203.dp, Modifier.width(360.dp).height(203.dp).clip(androidx.compose.foundation.shape.RoundedCornerShape(12.dp)))
                Text(w.t.ifBlank { "بدون عنوان" }, style = FavType.section, color = Fav.text, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Text(listOf(names, seenLabel(w)).filter { it.isNotEmpty() }.joinToString("، "), style = FavType.meta, color = Fav.muted, maxLines = 2)
            }
            Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(bottom = 40.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(16.dp)) {
                fun next() {
                    if ((Graph.library.work(w.key)?.rated ?: 0.0) > 0) done++ else Takes.set(RateOn.keysOf(w), TakeRules.SKIP, System.currentTimeMillis().toString())
                    at++
                }
                androidx.compose.runtime.key(w.key) { RateLines(remember { RateOn.of(w) }, RatePlace.SESSION, first = first) }
                FavButton(if (w.rated > 0) "التالي" else "تخطّ", { next() }, primary = true)
            }
        }
    }
}

// ── «لسا على رأيك؟» ─────────────────────────────────────────────────────────────

object DoubtAsk {
    /** May a question be asked now? The budget all questions share, on top of once a week. */
    fun take(): Boolean = com.favlib.tv.ui.watch.Asks.take()
    /** Found after the grid was drawn: kept for the next opening of the page. */
    internal var kept: TakeRules.Row? = null
    /** Counts it and gives the work to ask about; null = not now. */
    internal fun show(r: TakeRules.Row): Work? {
        val now = System.currentTimeMillis()
        if (now - TakeRules.at(Takes.all.value, TakeRules.ASKED, TakeRules.KEEP) < TakeRules.DOUBT_EVERY) return null
        if (Graph.library.work(r.w.key)?.rated != r.w.rated || !take()) return null
        Takes.edit { m, n -> TakeRules.set(TakeRules.set(m, r.keys, TakeRules.KEEP, now.toString(), n), TakeRules.ASKED, TakeRules.KEEP, now.toString(), n) }
        return r.w
    }
}

/** A quiet line over «الأعمال»: a work he liked much or not at all, rated long ago. Once a week at most, on both devices together.
 * It is there when the page opens or not at all: once the grid is [drawn] nothing may push it down. */
@Composable
internal fun DoubtLine(back: FocusRequester, drawn: Boolean) {
    var asked by remember { mutableStateOf(DoubtAsk.kept?.let { DoubtAsk.kept = null; DoubtAsk.show(it) }) }
    val late by rememberUpdatedState(drawn)
    var rating by remember { mutableStateOf<Work?>(null) }
    var inside by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) {
        if (asked != null) return@LaunchedEffect
        val r = withContext(Dispatchers.Default) { TakeRules.doubt(takeRows(SiteWorks.full.value.works), Takes.all.value, System.currentTimeMillis()) } ?: return@LaunchedEffect
        if (late) DoubtAsk.kept = r else asked = DoubtAsk.show(r)
    }
    rating?.let { w -> RateDialog(remember(w.key) { RateOn.of(w) }) { rating = null; back.tryFocus() } }
    val w = asked ?: return
    // the button he stands on goes away with the line
    fun close() { if (inside) back.tryFocus(); asked = null }
    Row(Modifier.fillMaxWidth().padding(top = 8.dp, start = Dims.start, end = Dims.padH).onFocusChanged { inside = it.hasFocus }, verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Text("لسا على رأيك؟ عطيته ${Fmt.one(w.rated)} ★، ${w.t}", style = FavType.meta, color = Fav.text, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false))
        FavButton("إي، يبقى", { close() }, dense = true)
        FavButton("غيّره", { close(); rating = w }, dense = true)
    }
}
