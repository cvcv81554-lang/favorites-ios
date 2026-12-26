package com.favlib.tv.player

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.BookmarkAdd
import androidx.compose.material.icons.filled.BookmarkRemove
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Repeat
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Fx
import com.favlib.tv.data.FxRules
import com.favlib.tv.data.Graph
import com.favlib.tv.data.Moments
import com.favlib.tv.data.PlaySpot
import com.favlib.tv.data.TakeRules
import com.favlib.tv.data.Takes
import com.favlib.tv.data.WatchItem
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.watch.fmtTime
import kotlinx.coroutines.delay

/** «كرّر مقطع»: a start, an end, and back to the start every time the end comes (ms). Pure (PlayToolsTest). */
internal data class PartLoop(val from: Long = -1, val to: Long = -1) {
    val on: Boolean get() = from >= 0 && to > from
    /** The start is marked, the end isn't. */
    val waiting: Boolean get() = from >= 0 && to < 0

    /** Next press: start, then end, then nothing. A second press before the first turns the two around; closer than two seconds is no part. */
    fun press(at: Long): PartLoop = when {
        on || from < 0 -> if (on) PartLoop() else PartLoop(at)
        kotlin.math.abs(at - from) < LEAST -> this
        else -> PartLoop(minOf(from, at), maxOf(from, at))
    }
    /** Where to go when the video is at [pos], null = nowhere. A jump past the end by hand is left alone. */
    fun back(pos: Long): Long? = if (on && pos in to..(to + 3_000)) from else null
    /** The video's end comes before the part's. */
    fun within(len: Long): PartLoop = if (on && len > 0 && to > len - 600) copy(to = (len - 600).coerceAtLeast(from + 1)) else this

    companion object { const val LEAST = 2_000L }
}

/** What both players can do with a place in the video: a repeated part and his moments. One per open video. */
internal class PlayTools(item: WatchItem, private val pos: () -> Long, private val len: () -> Long, /** Seconds really watched in this sitting. */ private val spent: () -> Int = { 0 }, private val seek: (Long) -> Unit) {
    /** The same video, but its title and performers can come a moment after the player. */
    var item = item; internal set
    var loop by mutableStateOf(PartLoop()); private set
    var note by mutableStateOf(""); private set

    fun pressLoop() {
        val was = loop
        loop = loop.press(pos()).within(len())
        note = when {
            loop.on -> { seek(loop.from); "أكرّر من ${clock(loop.from)} إلى ${clock(loop.to)}" }
            loop.waiting && was.waiting -> "اختر نهاية أبعد من البداية"
            loop.waiting -> ""
            else -> "وقف التكرار"
        }
    }
    fun clearLoop() { if (loop != PartLoop()) { note = if (loop.on) "وقف التكرار" else ""; loop = PartLoop() } }
    fun tick() { loop.back(pos())?.let(seek) }

    /** The moment at the place the video is at, if there is one. */
    fun here(): Int? = Moments.near(item.key, sec())
    fun toggleMoment() {
        val old = here()
        Moments.set(item, old ?: sec(), old == null)
        note = if (old == null) "حفظت اللحظة ${clock(pos())}" else "شلت اللحظة"
    }
    fun go(sec: Int) = seek(sec * 1000L)

    // ── the private mark (only while it is on here) ──
    /** null = nothing of his: an add-on item without a work. */
    fun on(): com.favlib.tv.ui.menus.RateOn? = com.favlib.tv.sites.SitePlay.pageOf(item.key)?.let { com.favlib.tv.ui.menus.RateOn.of(it, item.title) }
        ?: item.workKey?.let { Graph.library.work(it) }?.let { com.favlib.tv.ui.menus.RateOn.of(it) }
    fun spot() = PlaySpot(sec(), (spent() + 59) / 60, item.key)
    fun markFx(t: com.favlib.tv.ui.menus.RateOn) {
        if (Fx.add(t.keys(), "", spot()) == null) { note = "انحسبت قبل شوي"; return }
        note = "انحفظت"
        // he is watching it: seen now, whatever it was before
        val page = com.favlib.tv.sites.SitePlay.pageOf(item.key)
        if (page != null) com.favlib.tv.sites.SiteWorks.watched(page, item.title, 0)
        else t.work()?.let { w -> if (!w.seen || w.isOldWatch) Graph.library.setWorkSeen(w.key, true) }
    }
    fun toEnd(t: com.favlib.tv.ui.menus.RateOn) {
        val at = TakeRules.lastSpot(Takes.all.value, t.keys(), Fx.times(t.keys()))
        if (at == null) note = "ما فيه لحظة محفوظة هنا" else seek((at.first - 5).coerceAtLeast(0) * 1000L)
    }
    fun said() { note = "" }
    private fun sec() = (pos() / 1000).toInt()
    private fun clock(ms: Long) = fmtTime(ms / 1000.0)
}

@Composable
internal fun rememberPlayTools(item: WatchItem, pos: () -> Long, len: () -> Long, spent: () -> Int, seek: (Long) -> Unit): PlayTools {
    val t = remember(item.key) { PlayTools(item, pos, len, spent, seek) }
    androidx.compose.runtime.SideEffect { t.item = item }
    LaunchedEffect(t, t.loop.on) { while (t.loop.on) { delay(200); t.tick() } }
    LaunchedEffect(t, t.note) { if (t.note.isNotEmpty()) { delay(2_600); t.said() } }
    return t
}

/** «لحظاتي» and «كرّر مقطع» in either panel. [close] shuts the panel (the end of a part is marked on the video itself). */
internal fun LazyListScope.toolSection(t: PlayTools, first: Modifier, close: () -> Unit) {
    item(key = "moment-add") {
        val all by Moments.all.collectAsState()
        val here = remember(all, t) { t.here() }
        PanelRow(if (here == null) "احفظ هذي اللحظة" else "شيل هذي اللحظة", here != null, { t.toggleMoment() }, first,
            icon = if (here == null) Icons.Filled.BookmarkAdd else Icons.Filled.BookmarkRemove, sub = if (here == null) "ترجع لها بضغطة، وتلقاها في «لحظاتي»" else null)
    }
    item(key = "moments") {
        val all by Moments.all.collectAsState()
        val list = remember(all, t) { Moments.of(t.item.key) }
        if (list.isNotEmpty()) LazyRow(horizontalArrangement = Arrangement.spacedBy(2.dp), contentPadding = PaddingValues(vertical = 4.dp)) {
            items(list, key = { it }) { s -> FavChip(fmtTime(s.toDouble()), false, { t.go(s); close() }, icon = Icons.Filled.PlayArrow) }
        }
    }
    item(key = "fx") {
        val on by Fx.on.collectAsState()
        val all by Fx.all.collectAsState()
        val rate = remember(t, t.item) { t.on() }
        if (on && rate != null) androidx.compose.foundation.layout.Column {
            PanelRow("خلّصت عليه الحين", false, { t.markFx(rate); close() }, icon = Icons.Filled.CheckCircle)
            // behind a PIN the line says nothing by being there: it asks first
            val locked = com.favlib.tv.ui.lock.Private.locked()
            var ask by remember { mutableStateOf(false) }
            val there = remember(all, locked) { if (locked) FxRules.used(all) else TakeRules.lastSpot(Takes.all.value, rate.keys(), Fx.times(rate.keys())) != null }
            if (there) PanelRow("روح للحظة النهاية", false, { if (locked) ask = true else { t.toEnd(rate); close() } }, icon = Icons.Filled.SkipNext)
            if (ask) {
                val app = androidx.compose.ui.platform.LocalContext.current.applicationContext
                com.favlib.tv.ui.lock.PinVerifyDialog(remember { com.favlib.tv.ui.lock.PinStore(app) }, "دخّل الرمز", { ask = false }) { ask = false; t.toEnd(rate); close() }
            }
        }
    }
    item(key = "loop") {
        val l = t.loop
        PanelRow(when { l.on -> "وقّف التكرار"; l.waiting -> "نهاية التكرار هنا"; else -> "كرّر مقطع من هنا" }, l.on, { t.pressLoop(); close() }, icon = Icons.Filled.Repeat,
            sub = when { l.on -> "\u2066${fmtTime(l.from / 1000.0)} – ${fmtTime(l.to / 1000.0)}\u2069"; l.waiting -> "بدايته ${fmtTime(l.from / 1000.0)}"; else -> "بعدها اضغط OK عند النهاية" })
    }
}

/** On a seek bar as wide as this box (left to right): the repeated part, and a tick for each moment. */
@Composable
internal fun BarMarks(t: PlayTools, lenMs: Long, modifier: Modifier = Modifier) {
    if (lenMs <= 0) return
    val all by Moments.all.collectAsState()
    val list = remember(all, t) { Moments.of(t.item.key) }
    BoxWithConstraints(modifier.fillMaxWidth()) {
        val w = maxWidth
        fun x(ms: Long) = w * (ms.toFloat() / lenMs).coerceIn(0f, 1f)
        val l = t.loop
        if (l.from >= 0) Box(Modifier.offset(x = x(l.from)).width(if (l.on) (x(l.to) - x(l.from)).coerceAtLeast(3.dp) else 3.dp).fillMaxHeight().background(Fav.rose))
        for (s in list) Box(Modifier.offset(x = (x(s * 1000L) - 2.dp).coerceAtLeast(0.dp)).width(4.dp).fillMaxHeight().clip(RoundedCornerShape(2.dp)).background(Color.White))
    }
}

/** What the tools say over the video: a moment kept, a part being marked or repeated. */
@Composable
internal fun BoxScope.ToolNote(t: PlayTools) {
    val s = when { t.note.isNotEmpty() -> t.note; t.loop.waiting -> "بداية التكرار ${fmtTime(t.loop.from / 1000.0)}، اضغط OK عند النهاية، ورجوع يلغيه"; else -> return }
    Text(s, style = MaterialTheme.typography.titleSmall, color = Color.White,
        modifier = Modifier.align(Alignment.TopCenter).padding(top = 36.dp).clip(RoundedCornerShape(50)).background(Fav.overlay).padding(horizontal = 22.dp, vertical = 8.dp))
}
