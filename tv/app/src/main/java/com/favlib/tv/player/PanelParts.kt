package com.favlib.tv.player

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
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

// The panel sections that are the same in the main player and in the site player.

private val SPEEDS = listOf(0.75f, 1f, 1.25f, 1.5f, 2f)
private val SLEEPS = listOf(0 to "إيقاف", 15 to "15 د", 30 to "30 د", 60 to "60 د", -1 to "نهاية الفيديو")
private val PAD = PaddingValues(horizontal = 4.dp, vertical = 6.dp)

internal fun LazyListScope.speedSection(now: Float, choose: (Float) -> Unit) {
    item(key = "h-speed") { PanelHeader("السرعة") }
    item(key = "speed") {
        LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp), contentPadding = PAD) {
            items(SPEEDS, key = { it.toString() }) { v -> FavChip(speedLabel(v), selected = now == v, onClick = { choose(v) }) }
        }
    }
}

internal fun LazyListScope.sleepSection(choose: (Int) -> Unit) {
    item(key = "h-sleep") { PanelHeader("مؤقت النوم") }
    item(key = "sleep") {
        Column {
            LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp), contentPadding = PAD) {
                items(SLEEPS, key = { it.first }) { (min, label) ->
                    val sel = when { min == 0 -> SleepTimer.mode == 0; min < 0 -> SleepTimer.mode == 2; else -> SleepTimer.mode == 1 && SleepTimer.minutes == min }
                    FavChip(label, selected = sel, onClick = { choose(min) })
                }
            }
            if (SleepTimer.mode == 1) Note("يوقف بعد ${SleepTimer.leftMin} دقيقة")
        }
    }
}

/** Night sound, smooth motion, the picture, the information line. */
internal fun LazyListScope.comfortSections(w: PlayWatch) {
    item(key = "h-comfort") { PanelHeader("الصوت والصورة") }
    item(key = "night") {
        PanelRow("صوت الليل", PlayPrefs.night, onClick = { PlayPrefs.chooseNight(!PlayPrefs.night) }, icon = if (PlayPrefs.night) null else Icons.Filled.Bedtime,
            sub = if (PlayPrefs.night && !w.nightWorks) "الصوت رايح للسماعات مثل ما هو" else "يرفع الهمس ويخفّف الأصوات العالية")
    }
    item(key = "even") {
        PanelRow("نفس علو الصوت لكل الفيديوهات", PlayPrefs.even, onClick = { PlayPrefs.chooseEven(!PlayPrefs.even) }, icon = if (PlayPrefs.even) null else Icons.Filled.GraphicEq,
            sub = if (PlayPrefs.even && !w.nightWorks) "الصوت رايح للسماعات مثل ما هو" else "ما تحتاج ترفع وتنزّل مع كل فيديو")
    }
    item(key = "soft") {
        PanelRow("بداية هادية للصوت", PlayPrefs.soft, onClick = { PlayPrefs.chooseSoft(!PlayPrefs.soft) }, icon = if (PlayPrefs.soft) null else Icons.AutoMirrored.Filled.VolumeUp,
            sub = "يرتفع شوي شوي أول ما يشتغل")
    }
    if (w.rates) item(key = "smooth") {
        PanelRow("حركة ناعمة: " + if (PlayPrefs.smooth) "تلقائي" else "مقفّل", PlayPrefs.smooth, onClick = { PlayPrefs.chooseSmooth(!PlayPrefs.smooth) },
            icon = if (PlayPrefs.smooth) null else Icons.Filled.Movie, sub = "الشاشة تمشي على سرعة الفيديو")
    }
    item(key = "info-line") {
        PanelRow("معلومات التشغيل فوق الفيديو", PlayPrefs.info, onClick = { PlayPrefs.chooseInfo(!PlayPrefs.info) },
            icon = if (PlayPrefs.info) null else Icons.Filled.BarChart)
    }
    zoomSection(w)
    item(key = "h-look") { PanelHeader("إعدادات الصورة") }
    if (w.hdr) { item(key = "look-hdr") { Note("هذا الفيديو HDR — صورته تبقى مثل ما هي") }; return }
    item(key = "look") {
        LazyRow(horizontalArrangement = Arrangement.spacedBy(10.dp), contentPadding = PAD) {
            items(listOf("الأصلية" to Look(), "دافية للمساء" to Look.EVENING, "ألوان أقوى" to Look.VIVID), key = { it.first }) { (t, l) ->
                FavChip(t, selected = PlayPrefs.look == l, onClick = { PlayPrefs.chooseLook(l) })
            }
        }
    }
    item(key = "look-b") { Step("الإضاءة", PlayPrefs.look.bright, -5) { PlayPrefs.chooseLook(PlayPrefs.look.copy(bright = it)) } }
    item(key = "look-c") { Step("التباين", PlayPrefs.look.contrast, -5) { PlayPrefs.chooseLook(PlayPrefs.look.copy(contrast = it)) } }
    item(key = "look-s") { Step("الألوان", PlayPrefs.look.color, -5) { PlayPrefs.chooseLook(PlayPrefs.look.copy(color = it)) } }
    item(key = "look-w") { Step("الدفا", PlayPrefs.look.warm, 0) { PlayPrefs.chooseLook(PlayPrefs.look.copy(warm = it)) } }
    if (!PlayPrefs.look.off) item(key = "look-note") { Note("لو صار الفيديو يقطّع، رجّعها «الأصلية»") }
}

@Composable
private fun Step(name: String, v: Int, min: Int, set: (Int) -> Unit) {
    Row(Modifier.padding(horizontal = 8.dp, vertical = 2.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(name, style = MaterialTheme.typography.titleSmall, color = Fav.text, modifier = Modifier.width(110.dp))
        FavChip("أقل", selected = false, onClick = { set((v - 1).coerceAtLeast(min)) })
        Text("\u2066" + (if (v > 0) "+$v" else "$v") + "\u2069", style = MaterialTheme.typography.titleSmall, color = if (v == 0) Fav.muted else Fav.gold,
            textAlign = TextAlign.Center, modifier = Modifier.width(40.dp))
        FavChip("أكثر", selected = false, onClick = { set((v + 1).coerceAtMost(5)) })
    }
}

@Composable
private fun Note(t: String) = Text(t, style = MaterialTheme.typography.bodyMedium, color = Fav.muted, modifier = Modifier.padding(start = 8.dp))
