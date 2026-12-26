package com.favlib.tv.player

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.Bedtime
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.BarChart
import androidx.compose.material.icons.filled.Movie
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.theme.Fav
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.filled.Crop
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import com.favlib.tv.ui.components.enterAtStart
import com.favlib.tv.ui.components.rememberRowStart
import com.favlib.tv.ui.components.rowStart
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.menus.PanelPart
import kotlinx.coroutines.delay

// The panel of both players (▲): five sections as words at its top, the rows of the one with the focus under them.
// Order: ui/menus/Menus.kt. What both players have in common is here, the rest is in PlayerPanel.kt and SitePanel.kt.

/** The section he used last: ▲ opens there again. */
private var lastPart = PanelPart.PLAY

/** [rows] of one section; [first] goes to the first of them. */
@Composable
internal fun BoxScope.PanelShell(rows: LazyListScope.(part: PanelPart, first: Modifier) -> Unit) {
    var part by remember { mutableStateOf(lastPart) }
    val tab = remember { FocusRequester() }
    val tabs = rememberRowStart()
    val top = rememberRowStart()
    LaunchedEffect(Unit) { delay(40); tab.tryFocus() }
    Box(Modifier.fillMaxSize().background(Color(0x66000000)))
    Column(Modifier.align(Alignment.CenterStart).fillMaxHeight().width(520.dp).background(Fav.surface.copy(alpha = 0.96f))) {
        Row(Modifier.fillMaxWidth().padding(start = 23.dp, end = 12.dp, top = 28.dp, bottom = 10.dp).enterAtStart(tabs)) {
            for (p in PanelPart.entries) FavChip(
                p.title, p == part, { top.requester.tryFocus() }, if (p == part) Modifier.focusRequester(tab).rowStart(tabs) else Modifier,
                onFocused = { part = p; lastPart = p }, dense = true,
            )
        }
        key(part) {
            LazyColumn(
                Modifier.fillMaxWidth().weight(1f).enterAtStart(top), contentPadding = PaddingValues(start = 20.dp, end = 20.dp, bottom = 24.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) { rows(part, Modifier.rowStart(top)) }
        }
    }
}

private val SPEEDS = listOf(0.75f, 1f, 1.25f, 1.5f, 2f)
private val SLEEPS = listOf(0 to "إيقاف", 15 to "15 د", 30 to "30 د", 60 to "60 د", -1 to "نهاية الفيديو")

/** One of a few in a row, entered at the one in use. */
@Composable
internal fun <T> PanelChips(options: List<Pair<String, T>>, now: T?, modifier: Modifier = Modifier, choose: (T) -> Unit) {
    val start = rememberRowStart()
    val at = options.indexOfFirst { it.second == now }.coerceAtLeast(0)
    Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = 3.dp, vertical = 4.dp).enterAtStart(start), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        options.forEachIndexed { i, (label, v) -> FavChip(label, v == now, { choose(v) }, if (i == at) modifier.rowStart(start) else Modifier) }
    }
}

/** «التشغيل»: how fast, until when. */
internal fun LazyListScope.playRows(first: Modifier, speed: Float, onSpeed: (Float) -> Unit, onSleep: (Int) -> Unit) {
    item(key = "h-speed") { PanelHeader("السرعة") }
    item(key = "speed") { PanelChips(SPEEDS.map { speedLabel(it) to it }, speed, first, onSpeed) }
    item(key = "h-sleep") { PanelHeader("مؤقت النوم") }
    item(key = "sleep") {
        Column {
            val now = when (SleepTimer.mode) { 0 -> 0; 2 -> -1; else -> SleepTimer.minutes }
            PanelChips(SLEEPS.map { it.second to it.first }, now, choose = onSleep)
            if (SleepTimer.mode == 1) Note("يوقف بعد ${SleepTimer.leftMin} دقيقة")
        }
    }
}

internal fun LazyListScope.darkRow(onDark: () -> Unit) {
    item(key = "dark") { PanelRow("تعتيم", false, onDark, sub = "يوقف الفيديو والشاشة سودا، وأي زر يرجّعه", icon = Icons.Filled.Bedtime) }
}

/** «الصوت»: what the app does to it. */
internal fun LazyListScope.soundRows(w: PlayWatch, first: Modifier) {
    item(key = "night") {
        PanelRow("صوت الليل", PlayPrefs.night, onClick = { PlayPrefs.chooseNight(!PlayPrefs.night) }, modifier = first, icon = if (PlayPrefs.night) null else Icons.Filled.Bedtime,
            sub = if (PlayPrefs.night && !w.nightWorks) "الصوت رايح للسماعات مثل ما هو" else "يرفع الهمس ويخفّف الأصوات العالية")
    }
    item(key = "even") {
        PanelRow("نفس علو الصوت", PlayPrefs.even, onClick = { PlayPrefs.chooseEven(!PlayPrefs.even) }, icon = if (PlayPrefs.even) null else Icons.Filled.GraphicEq,
            sub = if (PlayPrefs.even && !w.nightWorks) "الصوت رايح للسماعات مثل ما هو" else "ما تحتاج ترفع وتنزّل مع كل فيديو")
    }
    item(key = "soft") {
        PanelRow("بداية هادية للصوت", PlayPrefs.soft, onClick = { PlayPrefs.chooseSoft(!PlayPrefs.soft) }, icon = if (PlayPrefs.soft) null else Icons.AutoMirrored.Filled.VolumeUp,
            sub = "يرتفع شوي شوي أول ما يشتغل")
    }
}

/** «الصورة»: its size, its colours, how it moves, the information line. */
internal fun LazyListScope.pictureRows(w: PlayWatch, first: Modifier) {
    val group = w.group
    item(key = "h-zoom") { PanelHeader("حجم الصورة") }
    item(key = "zoom") {
        val now = Zoom.of(PlayPrefs.zooms, group)
        val steps = Zoom.STEPS.map { it.second to it.first } + (if (Zoom.STEPS.none { it.first == now }) listOf("\u2066$now%\u2069" to now) else emptyList())
        PanelChips(steps, now, first) { PlayPrefs.chooseZoom(group, it) }
    }
    item(key = "trim") {
        if (w.trim > 0 && w.trim != Zoom.of(PlayPrefs.zooms, group)) PanelRow("شيل الحواف السوداء", false, { PlayPrefs.chooseZoom(group, w.trim) }, icon = Icons.Filled.Crop)
    }
    item(key = "zoom-all") {
        val now = Zoom.of(PlayPrefs.zooms, group)
        val all = Zoom.of(PlayPrefs.zooms, Zoom.ALL)
        PanelRow(if (all == now) "نفس الحجم لكل الفيديوهات" else "خلّه لكل الفيديوهات", all == now, { PlayPrefs.zoomForAll(now) },
            icon = if (all == now) null else Icons.Filled.Crop, sub = if (group.startsWith("site:")) "وإلا ينحفظ لهذا الموقع بس" else if (group.isEmpty() || group == Zoom.ALL) null else "وإلا ينحفظ لهذا الاستديو بس")
    }
    item(key = "h-look") { PanelHeader("ألوان الفيديو") }
    if (w.hdr) item(key = "look-hdr") { Note("هذا الفيديو HDR، صورته تبقى مثل ما هي") } else {
        item(key = "look") { PanelChips(Look.NAMED, PlayPrefs.look) { PlayPrefs.chooseLook(it) } }
        item(key = "look-b") { Step("الإضاءة", PlayPrefs.look.bright, -5) { PlayPrefs.chooseLook(PlayPrefs.look.copy(bright = it)) } }
        item(key = "look-c") { Step("التباين", PlayPrefs.look.contrast, -5) { PlayPrefs.chooseLook(PlayPrefs.look.copy(contrast = it)) } }
        item(key = "look-s") { Step("الألوان", PlayPrefs.look.color, -5) { PlayPrefs.chooseLook(PlayPrefs.look.copy(color = it)) } }
        item(key = "look-w") { Step("الدفا", PlayPrefs.look.warm, 0) { PlayPrefs.chooseLook(PlayPrefs.look.copy(warm = it)) } }
        item(key = "look-note") { if (!PlayPrefs.look.off) Note("لو صار الفيديو يقطّع، رجّعها «الأصلية»") }
    }
    item(key = "h-motion") { PanelHeader("الحركة والمعلومات") }
    if (w.rates) item(key = "smooth") {
        PanelRow("حركة ناعمة", PlayPrefs.smooth, onClick = { PlayPrefs.chooseSmooth(!PlayPrefs.smooth) },
            icon = if (PlayPrefs.smooth) null else Icons.Filled.Movie, sub = "الشاشة تمشي على سرعة الفيديو")
    }
    item(key = "info-line") {
        PanelRow("معلومات التشغيل", PlayPrefs.info, onClick = { PlayPrefs.chooseInfo(!PlayPrefs.info) }, icon = if (PlayPrefs.info) null else Icons.Filled.BarChart, sub = "سطر فوق الفيديو: الدقة والسرعة")
    }
}

@Composable
private fun Step(name: String, v: Int, min: Int, set: (Int) -> Unit) {
    Row(Modifier.padding(horizontal = 8.dp, vertical = 2.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(name, style = MaterialTheme.typography.titleSmall, color = Fav.text, modifier = Modifier.width(110.dp))
        FavChip("أقل", selected = false, onClick = { set((v - 1).coerceAtLeast(min)) })
        Text("\u2066" + (if (v > 0) "+$v" else "$v") + "\u2069", style = MaterialTheme.typography.titleSmall, color = if (v == 0) Fav.muted else Fav.text,
            textAlign = TextAlign.Center, modifier = Modifier.width(40.dp))
        FavChip("أكثر", selected = false, onClick = { set((v + 1).coerceAtMost(5)) })
    }
}

@Composable
private fun Note(t: String) = Text(t, style = MaterialTheme.typography.bodyMedium, color = Fav.muted, modifier = Modifier.padding(start = 8.dp))

/** Playing fast while the button is held. */
@Composable
internal fun BoxScope.FastMark(speed: Float) = Text("\u2066" + speedLabel(speed) + " ▶▶\u2069", style = MaterialTheme.typography.titleLarge, color = Color.White,
    modifier = Modifier.align(Alignment.TopCenter).padding(top = 36.dp).background(Fav.badgeBg, androidx.compose.foundation.shape.RoundedCornerShape(50)).padding(horizontal = 22.dp, vertical = 8.dp))

/** Started at his usual place: ◀ goes back to the start. */
@Composable
internal fun BoxScope.FromStartLine() = Text("بدا من مكانك المعتاد     ◀ من البداية", style = com.favlib.tv.ui.theme.FavType.meta, color = Color.White,
    modifier = Modifier.align(Alignment.TopStart).padding(start = 48.dp, top = 112.dp).background(Fav.badgeBg, androidx.compose.foundation.shape.RoundedCornerShape(50)).padding(horizontal = 18.dp, vertical = 8.dp))
