@file:OptIn(ExperimentalTvMaterial3Api::class)

package com.favlib.tv.discover

import androidx.compose.ui.draw.clip
import com.favlib.tv.ui.theme.Radius
import com.favlib.tv.ui.theme.FavType
import kotlinx.coroutines.delay
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.ThumbDown
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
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
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.data.LibraryStore
import com.favlib.tv.data.Suggestion
import com.favlib.tv.data.TasteSummary
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.theme.Fav

/** Sends «أضف» / «مو ذوقي» to the phone as a TV edit (hidden here at once). */
fun suggestionAction(s: Suggestion, act: String) {
    try { (Graph.library as? LibraryStore)?.suggestionAction(s.id, act) } catch (e: Exception) { }
}

/** «ذوقك» card: what he likes and rates lower, with weights (from the phone). */
@Composable
fun TasteCard(t: TasteSummary?, modifier: Modifier = Modifier) {
    // No taste data yet: no empty card. The screen subtitle already says what to do on the phone.
    if (t == null) return
    Column(modifier.padding(start = Dims.start, end = Dims.padH, top = 16.dp).fillMaxWidth()) {
        if (!t.sufficient) Text("قيّم 3 ممثلات على الأقل (أو علّمهن مفضلة) عشان نفهم ذوقك.", style = FavType.meta, color = Fav.muted, maxLines = 1)
        else {
            Text("ذوقك", style = FavType.section, color = Fav.text)
            Text("من تقييمك لـ ${t.performers} ممثلة و${t.works} عمل", style = FavType.meta, color = Fav.muted)
            Spacer(Modifier.height(8.dp))
            if (t.likes.isNotEmpty()) TasteLine("تميل لـ", t.likes.joinToString("   ") { "${it.label} +${it.w}" }, Fav.text)
            if (t.dislikes.isNotEmpty()) TasteLine("تقيّمها أقل", t.dislikes.joinToString("   ") { "${it.label} ${it.w}" }, Fav.muted)
            if (t.likes.isEmpty() && t.dislikes.isEmpty()) Text("ذوقك متنوع، ما فيه نمط واضح للحين.", style = FavType.meta, color = Fav.muted)
        }
        for (e in t.errors) Text(e, style = FavType.meta, color = Fav.rose, maxLines = 1)
    }
}

@Composable
private fun TasteLine(label: String, words: String, color: androidx.compose.ui.graphics.Color) = Row(Modifier.padding(vertical = 2.dp)) {
    Text(label, style = FavType.meta, color = Fav.muted, modifier = Modifier.width(96.dp))
    Text(words, style = FavType.cardTitle, color = color, maxLines = 2)
}

/** Details of one suggestion: reasons, warnings, facts, photos, and add / dismiss. */
@Composable
fun SuggestionDialog(s: Suggestion, onClose: (acted: Boolean) -> Unit) {
    val primary = remember { FocusRequester() }
    var photos by remember(s.id) { mutableStateOf(listOf(s.image).filter { it.startsWith("https://") }) }
    LaunchedEffect(s.id) {
        if (!s.id.startsWith("tp:")) {
            val more = StashDbClient.photos(s.id)
            if (more.isNotEmpty()) photos = (photos + more).distinct().take(6)
        }
    }
    LaunchedEffect(Unit) { delay(60); runCatching { primary.requestFocus() } }   // the dialog window composes first
    Dialog(onDismissRequest = { onClose(false) }, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Row(
            Modifier.background(Fav.surface, Radius.panel).padding(24.dp),
            horizontalArrangement = Arrangement.spacedBy(28.dp),
        ) {
            FavImage(photos.firstOrNull() ?: "", 200.dp, 300.dp, Modifier.size(200.dp, 300.dp).clip(Radius.card), placeholder = s.name.take(1))
            Column(Modifier.width(540.dp)) {
                Row(verticalAlignment = Alignment.Bottom) {
                    Text(s.name, style = FavType.pageTitle, color = Fav.text, maxLines = 1)
                    Spacer(Modifier.width(12.dp))
                    DiscoverLogic.matchLabel(s)?.let { Text(it, style = FavType.section, color = Fav.gold) }
                }
                Spacer(Modifier.height(8.dp))
                if (s.facts.isNotEmpty()) Text(s.facts.joinToString("   "), style = FavType.meta, color = Fav.muted, maxLines = 2)
                Spacer(Modifier.height(10.dp))
                val why = s.reasons.ifEmpty { listOf(s.why).filter { it.isNotBlank() } }
                for (r in why.take(4)) Text(r, style = MaterialTheme.typography.bodyMedium, color = Fav.text, maxLines = 2)
                for (w in s.warn.take(2)) Text(w, style = MaterialTheme.typography.bodyMedium, color = Fav.rose, maxLines = 2)
                Spacer(Modifier.height(6.dp))
                Text(if (s.src.isNotEmpty()) "المصدر: ${s.src}" else if (s.id.startsWith("tp:")) "المصدر: ThePornDB" else "المصدر: StashDB",
                    style = MaterialTheme.typography.bodySmall, color = Fav.muted)
                if (photos.size > 1) {
                    Spacer(Modifier.height(8.dp))
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        for (p in photos.drop(1).take(4)) Box { FavImage(p, 60.dp, 90.dp, Modifier.size(60.dp, 90.dp).clip(Radius.badge)) }
                    }
                }
                Spacer(Modifier.height(16.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    FavButton("أضفها لمكتبتي", { suggestionAction(s, "add"); onClose(true) }, Modifier.focusRequester(primary), icon = Icons.Filled.Add, primary = true)
                    FavButton("مو ذوقي", { suggestionAction(s, "dismiss"); onClose(true) }, icon = Icons.Filled.ThumbDown)
                    FavButton("رجوع", { onClose(false) })
                }
                Spacer(Modifier.height(6.dp))
                Text("الإضافة والإخفاء يوصلون للجوال مع المزامنة الجاية.", style = MaterialTheme.typography.bodySmall, color = Fav.muted)
            }
        }
    }
}
