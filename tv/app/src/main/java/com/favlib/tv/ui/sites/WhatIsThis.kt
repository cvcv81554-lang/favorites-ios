package com.favlib.tv.ui.sites

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.sites.PictureHash
import com.favlib.tv.sites.Recognize
import com.favlib.tv.sites.SiteMedia
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.freshPress
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.watch.Spinner
import kotlinx.coroutines.delay

/** «وش هذا الفيديو؟» from a card's menu: `WhatIsThis.open(page, title, performerIds)`; [WhatIsDialog] shows it. */
object WhatIsThis {
    internal class Ask(val page: String, val title: String, val who: List<String>)
    internal var asked by mutableStateOf<Ask?>(null)
    fun open(page: String, title: String, who: List<String>) { asked = Ask(page, title, who) }
}

@Composable
fun WhatIsDialog() {
    val a = WhatIsThis.asked ?: return
    Dialog(onDismissRequest = { WhatIsThis.asked = null }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        WhatIsCard(a.page, a.title, a.who, null, Modifier.freshPress()) { WhatIsThis.asked = null }
    }
}

/** Reads the video's pictures and says what it is. Leaving it stops the reading. */
@Composable
internal fun WhatIsCard(page: String, title: String, who: List<String>, media: SiteMedia?, modifier: Modifier = Modifier, close: () -> Unit) {
    var answer by remember(page) { mutableStateOf<Recognize.Answer?>(null) }
    var done by remember(page) { mutableIntStateOf(0) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(page) { answer = Recognize.ask(page, media, who) { done = it } }
    LaunchedEffect(Unit) { delay(80); focus.tryFocus() }
    Column(
        modifier.width(640.dp).background(Fav.surface, RoundedCornerShape(20.dp)).padding(28.dp),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text("وش هذا الفيديو؟", style = MaterialTheme.typography.headlineSmall, color = Fav.gold)
        when (val a = answer) {
            null -> {
                if (title.isNotBlank()) Line(title, Fav.muted)
                Spinner(40.dp)
                Line(if (done == 0) "أجيب الفيديو…" else "أقرأ صوره: $done من ${PictureHash.FRAMES}", Fav.text)
                Line("ممكن ياخذ دقيقة أو دقيقتين", Fav.muted)
            }
            is Recognize.Answer.Failed -> { Line(a.why, Fav.text); Line("ما تغيّر شي", Fav.muted) }
            is Recognize.Answer.Unknown -> { Line("ما لقيت له تطابق في StashDB", Fav.text); Line("مو كل فيديو مسجّل هناك", Fav.muted) }
            is Recognize.Answer.Found -> Found(a, who)
        }
        FavButton(if (answer == null) "إلغاء" else "تمام", close, Modifier.focusRequester(focus), primary = answer != null)
    }
}

@Composable
private fun Found(a: Recognize.Answer.Found, who: List<String>) {
    val s = a.match.scene
    Text(s.title.ifBlank { "بدون عنوان" }, style = MaterialTheme.typography.titleLarge, color = Fav.text, maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
    val sub = listOf(s.studio, s.date).filter { it.isNotBlank() }.joinToString(" · ")
    if (sub.isNotEmpty()) Line(sub, Fav.muted)
    val names = a.match.named.map { it.credited.ifBlank { it.name } }
    if (names.isNotEmpty()) Line(names.joinToString("، ") + if (a.match.unnamed > 0) " +${a.match.unnamed}" else "", Fav.text)
    val asked = remember(who) { who.mapNotNull { id -> runCatching { Graph.library.performer(id) }.getOrNull()?.let { id to it.name } } }
    Row {
        Line(when {
            !a.match.sure -> "تشابه قوي، بس مو مؤكد"
            asked.isEmpty() -> "مؤكد من الصورة"
            asked.any { it.first in a.hers } -> "مؤكد: ${asked.filter { it.first in a.hers }.joinToString("، ") { it.second }} فيه"
            else -> "${asked.first().second} مو فيه"
        }, if (a.match.sure) Fav.ok else Fav.gold)
    }
}

@Composable
private fun Line(t: String, color: androidx.compose.ui.graphics.Color) =
    Text(t, style = MaterialTheme.typography.bodyLarge, color = color, maxLines = 2, overflow = TextOverflow.Ellipsis, textAlign = TextAlign.Center)
