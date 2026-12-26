package com.favlib.tv.ui.menus

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Undo
import androidx.compose.material.icons.filled.CalendarMonth
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.Today
import androidx.compose.material.icons.outlined.Circle
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.tv.material3.Text
import com.favlib.tv.data.EditLogic
import com.favlib.tv.data.Fx
import com.favlib.tv.data.FxRules
import com.favlib.tv.data.Graph
import com.favlib.tv.data.LibraryStore
import com.favlib.tv.data.OldWatch
import com.favlib.tv.data.PlaySpot
import com.favlib.tv.data.TakeRules
import com.favlib.tv.data.Takes
import com.favlib.tv.data.Work
import com.favlib.tv.sites.SiteMarks
import com.favlib.tv.sites.SiteWorkRules
import com.favlib.tv.sites.SiteWorks
import com.favlib.tv.sites.WorkMark
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.StarsRow
import com.favlib.tv.ui.components.freshPress
import com.favlib.tv.ui.components.panel
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.screens.Choice
import com.favlib.tv.ui.screens.ChoiceDialog
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** «شفته 3 مايو 2026», «شفته من زمان», «شفته 2019», "" when he hasn't. */
fun seenLabel(w: Work): String = when {
    !w.seen -> ""
    w.wd.isNotEmpty() -> "شفته ${Fmt.date(w.wd)}"
    w.isOldWatch -> OldWatch.label(w.wo)
    else -> "شفته"
}

/**
 * What is rated: a library work, a site video, or what a player just showed. [see]: null = «ما شفته», "" = today, else `wo`.
 * Rating never marks it as seen: that is a question of its own.
 */
class RateOn(
    val title: String, /** Halves are kept: a site video. A library work takes whole stars from here. */ val half: Boolean,
    val work: () -> Work?, val stars: () -> Double, val rate: (Double) -> Unit, val see: (String?) -> Unit, val keys: () -> List<String>,
) {
    companion object {
        fun keysOf(w: Work) = FxRules.keys(w, SiteWorks.linked(w.key))
        fun of(w: Work): RateOn {
            fun now() = Graph.library.work(w.key)
            return RateOn(w.t, w.fromSite, ::now, { now()?.rated ?: if (w.fromSite) SiteWorks.stars(w.page) else 0.0 },
                { v -> if (w.fromSite) SiteMarks.rate(w.page, v) else Graph.library.rateWork(w.key, Math.round(v).toInt()) },
                { wo -> mark(w.key, wo) }, { keysOf(now() ?: w) })
        }
        /** After a site video: its own stars, or those of the library work it surely is. */
        fun of(page: String, title: String): RateOn {
            fun now() = SiteMarks.data.works[page]?.wk?.ifEmpty { null }?.let { Graph.library.work(it) } ?: SiteWorks.work(SiteWorkRules.PREFIX + page)
            return RateOn(title, true, ::now, { SiteWorks.stars(page) }, { SiteWorks.rate(page, title, it) },
                { wo -> now()?.let { mark(it.key, wo) } }, { now()?.let { keysOf(it) } ?: listOf(SiteWorkRules.PREFIX + page) })
        }
        fun mark(key: String, wo: String?) = when (wo) { null -> Graph.library.setWorkSeen(key, false); "" -> Graph.library.setWorkSeen(key, true); else -> { val works = SiteWorks.full.value.works; Graph.library.setWorkOld(key, wo); closeHistory(key); goOn(key, works) } }

        /** «من زمان» is not one of the things he watched lately ([OldWatch.closes]). */
        private fun closeHistory(key: String) {
            val pages = (Graph.library.work(key)?.pages.orEmpty() + SiteWorks.linked(key)).mapTo(HashSet()) { SiteWorkRules.PREFIX + it }
            for (h in Graph.watch.history.value.values.toList()) {
                if (h.item.workKey != key && h.item.key !in pages || !OldWatch.closes(h.pos, h.len, h.done)) continue
                if (h.done) Graph.watch.markDone(h.item, false)
                Graph.watch.removeProgress(h.item.key)
            }
        }
        /** «أعمالها بالترتيب» doesn't wait at a work he marked «من زمان». [works]: as they were before it. */
        fun goOn(key: String, works: List<Work>) { aside.launch { com.favlib.tv.data.SeriesRuns.passed(key, works, Fmt.today()) } }
        private val aside = kotlinx.coroutines.CoroutineScope(kotlinx.coroutines.SupervisorJob() + kotlinx.coroutines.Dispatchers.Default)
    }
}

/** «متى شفته؟»: today, long ago, a year. The same three everywhere. */
@Composable
fun WhenMenu(onDismiss: () -> Unit, pick: (String) -> Unit) {
    var years by remember { mutableStateOf(false) }
    if (years) { YearPick({ years = false }, pick); return }
    MenuPanel("متى شفته؟", onDismiss, note = "من زمان ما تنحسب مشاهدة جديدة", again = years) { first ->
        MenuRow("اليوم", Icons.Filled.Today, Modifier.focusRequester(first)) { pick("") }
        MenuRow("من زمان", Icons.Filled.History) { pick(OldWatch.LONG) }
        MenuRow("سنة…", Icons.Filled.CalendarMonth) { years = true }
    }
}
@Composable
private fun YearPick(onDismiss: () -> Unit, pick: (String) -> Unit) =
    ChoiceDialog("بأي سنة؟", OldWatch.choices().map { Choice(it.toString(), it.toString()) }, "", allLabel = null, onPick = { c -> c?.let { pick(it.id) } }, onDismiss = onDismiss)

/** What was before the first press here, for «تراجع». */
private class Was(val stars: Double, val work: Work?, val site: WorkMark?)

/**
 * The lines themselves, in the dialog, on the players' «خلصته» cards and in «قيّم القديم». Every press is kept at once.
 * [spot]: where the player was, for the private mark.
 */
@Composable
fun RateLines(t: RateOn, place: RatePlace, modifier: Modifier = Modifier, first: FocusRequester? = null, touched: () -> Unit = {}, spot: (() -> PlaySpot)? = null, onOk: () -> Unit = {}) {
    val prefs = androidx.compose.ui.platform.LocalContext.current.getSharedPreferences("display_options", 0)
    var more by remember { mutableStateOf(prefs.getBoolean("rate_more", false)) }
    val takes by Takes.all.collectAsState()
    // read again after every change: what it writes comes back through these
    val lib by SiteWorks.full.collectAsState()
    val marks by Fx.all.collectAsState()
    val fxOn by Fx.on.collectAsState()
    val w = remember(lib, t) { t.work() }
    val was = remember(t) { Was(t.stars(), t.work(), t.work()?.takeIf { it.fromSite }?.let { SiteMarks.data.works[it.page] }) }
    var value by remember(t) { mutableDoubleStateOf(was.stars) }
    val kept = remember(t) { doubleArrayOf(was.stars) }
    var mine by remember(t) { mutableStateOf<Long?>(null) }
    var moved by remember(t) { mutableStateOf(false) }
    var years by remember { mutableStateOf(false) }
    fun keep() {
        if (value == kept[0]) return
        val before = kept[0]
        kept[0] = value; t.rate(value)
        Takes.edit { m, now -> TakeRules.rated(m, t.keys(), value, before, now) }
    }
    LaunchedEffect(value) { delay(350); keep() }
    DisposableEffect(t) { onDispose { keep() } }
    fun see(wo: String) {
        touched(); moved = true
        t.see(wo)
        // marked before he said when: the mark has the time of the watch
        mine?.let { m -> val to = FxRules.whenFor(wo, Fx.times(t.keys()) - m, System.currentTimeMillis()); Fx.move(t.keys(), m, to); mine = to }
    }
    fun undo() {
        touched()
        value = was.stars; keep()
        mine?.let { Fx.remove(t.keys(), it) }; mine = null
        if (moved) { moved = false; back(t, was) }
    }
    val rows = RateRow.shown(place, true, fxOn, seen = w?.seen == true && !moved, cast = w?.who?.size ?: 1, more = more)
    // on a player's card the rest scrolls: the next video and its buttons stay on the screen
    val scroll = if (place == RatePlace.PLAYER && more) Modifier.heightIn(max = 210.dp).verticalScroll(rememberScrollState()) else Modifier
    Column(modifier.then(scroll).fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        for (r in rows) when (r) {
            RateRow.STARS -> StarsRow(value, if (t.half) 0.5 else 1.0, first?.let { Modifier.focusRequester(it) } ?: Modifier, onOk = { keep(); onOk() }) { touched(); value = it }
            RateRow.WHEN -> Line(w?.let(::seenLabel)?.ifEmpty { null } ?: "متى شفته؟") {
                FavButton("اليوم", { see("") }, dense = true)
                FavButton("من زمان", { see(OldWatch.LONG) }, dense = true)
                FavButton("سنة…", { years = true }, dense = true)
            }
            RateRow.FX -> Line("خلّصت عليه؟") {
                val on = mine != null
                val before = remember(marks, on) { if (place == RatePlace.PLAYER || com.favlib.tv.ui.lock.Private.locked()) 0 else Fx.times(t.keys()).size - if (on) 1 else 0 }
                if (before > 0) Text("قبلها ${FxRules.count(before)}", style = FavType.meta, color = Fav.muted)
                FavButton("نعم", {
                    touched()
                    val m = mine
                    if (m != null) { Fx.remove(t.keys(), m); mine = null }
                    else {
                        mine = Fx.add(t.keys(), if (place != RatePlace.PLAYER && w?.isOldWatch == true) w.wo else "", spot?.invoke())
                        // a site video without a record: he has seen it, nobody knows when. Without this it is in no list; the day is his to choose above
                        if (w == null && place != RatePlace.PLAYER && t.keys().firstOrNull()?.startsWith(SiteWorkRules.PREFIX) == true) { t.see(OldWatch.LONG); moved = true }
                    }
                }, icon = if (on) Icons.Filled.CheckCircle else Icons.Outlined.Circle, iconTint = if (on) Fav.gold else null, dense = true)
            }
            RateRow.REDO -> Line("يستاهل أعيده؟") {
                val v = TakeRules.redo(takes, t.keys())
                for ((label, x) in listOf("نعم" to true, "لا" to false)) FavButton(label, { touched(); Takes.set(t.keys(), TakeRules.REDO, if (v == x) "" else if (x) "1" else "0") },
                    icon = if (v == x) Icons.Filled.CheckCircle else Icons.Outlined.Circle, iconTint = if (v == x) Fav.gold else null, dense = true)
            }
            RateRow.HEAT -> Line("كم يثيرك") {
                // behind a PIN: what he said before is not shown here
                var heat by remember(t) { mutableDoubleStateOf(if (com.favlib.tv.ui.lock.Private.locked()) 0.0 else TakeRules.heat(Takes.all.value, t.keys())) }
                var set by remember(t) { mutableStateOf(false) }
                LaunchedEffect(heat) { if (set) { delay(350); Takes.set(t.keys(), TakeRules.HEAT, if (heat > 0) heat.toString() else "") } }
                DisposableEffect(t) { onDispose { if (set) Takes.set(t.keys(), TakeRules.HEAT, if (heat > 0) heat.toString() else "") } }
                StarsRow(heat, 0.5, none = "") { touched(); set = true; heat = it }
            }
            RateRow.LIKE -> {
                val on = TakeRules.likes(takes, t.keys())
                Picks("وش عجبك؟", LikeChoice.all(w?.tg.orEmpty(), on), on) { x -> touched(); Takes.edit { m, now -> TakeRules.toggleLike(m, t.keys(), x, now) } }
            }
            RateRow.HER -> {
                val on = TakeRules.her(takes, t.keys())
                Picks("من اللي عجبتك فيه؟", w?.who.orEmpty().mapNotNull { id -> Graph.library.performer(id)?.let { id to it.name } }, listOf(on)) { x -> touched(); Takes.set(t.keys(), TakeRules.HER, if (x == on) "" else x) }
            }
        }
        FavButton(if (more) "أقل" else "أكثر", { touched(); more = !more; prefs.edit().putBoolean("rate_more", more).apply() }, dense = true)
        if (value != was.stars || mine != null || moved) FavButton("تراجع", ::undo, icon = Icons.AutoMirrored.Filled.Undo, dense = true)
    }
    if (years) YearPick({ years = false }) { years = false; see(it) }
}

/** The seen mark as it was. A day comes back by an edit of that day. */
private fun back(t: RateOn, was: Was) {
    val o = was.work
    val site = was.site
    when {
        o == null || !o.seen -> t.see(null)
        o.isOldWatch -> t.see(o.wo)
        o.fromSite && site != null -> SiteMarks.backTo(o.page, site)
        o.wd.isNotEmpty() -> (Graph.library as? LibraryStore)?.seenOn(o.key, EditLogic.noon(o.wd))
        else -> t.see("")
    }
}

@Composable
private fun Line(text: String, content: @Composable () -> Unit) = Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
    Text(text, style = FavType.cardTitle, color = Fav.text, maxLines = 1, modifier = Modifier.weight(1f))
    content()
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Picks(title: String, items: List<Pair<String, String>>, on: List<String>, tap: (String) -> Unit) = Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(4.dp)) {
    Text(title, style = FavType.cardTitle, color = Fav.text)
    FlowRow(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        for ((id, label) in items) FavChip(label, id in on, { tap(id) }, dense = true)
    }
}

/** The one rating dialog of a work: from a card's menu, its page, a player. */
@Composable
fun RateDialog(t: RateOn, onDismiss: () -> Unit) {
    val first = remember { FocusRequester() }
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.freshPress().heightIn(max = 510.dp).panel(600.dp).verticalScroll(rememberScrollState()), horizontalAlignment = Alignment.CenterHorizontally) {
            Text(t.title.ifBlank { "بدون عنوان" }, style = FavType.section, color = Fav.text, maxLines = 2)
            RateLines(t, RatePlace.SHEET, Modifier.padding(vertical = 16.dp), first, onOk = onDismiss)
            FavButton("تم", onDismiss, primary = true)
        }
    }
    LaunchedEffect(Unit) { delay(80); first.tryFocus() }
}
