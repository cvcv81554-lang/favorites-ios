package com.favlib.tv.ui.components

import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.NotInterested
import androidx.compose.material.icons.filled.OpenInFull
import androidx.compose.material.icons.filled.PushPin
import androidx.compose.material.icons.automirrored.filled.Undo
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.data.Performer
import com.favlib.tv.data.Suggestion
import com.favlib.tv.data.Work
import com.favlib.tv.sites.SiteMarks
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.watch.Ignored
import com.favlib.tv.watch.MyRow
import com.favlib.tv.watch.MyRows
import com.favlib.tv.watch.RowKind
import kotlinx.coroutines.delay

/** The long-press menu of a suggested card: open it, pin her as a row, «لا تقترح لي هذا». */
class SuggestMenu {
    class Target(val title: String, val key: String, val pin: MyRow?, val open: () -> Unit)
    var target by mutableStateOf<Target?>(null)

    fun work(w: Work, open: () -> Unit) { target = Target(w.t.ifBlank { "بدون عنوان" }, Ignored.workKey(w.key), null, open) }
    fun performer(p: Performer, open: () -> Unit) { target = Target(p.name, Ignored.performerKey(p.id), MyRow(RowKind.PERFORMER.id, p.id, p.name), open) }
    fun suggestion(s: Suggestion, open: () -> Unit) { target = Target(s.name, Ignored.suggestionKey(s.id), null, open) }
}

/** [onGone]: the card is leaving its row (hand the focus on). */
@Composable
fun rememberSuggestMenu(onGone: () -> Unit = {}): SuggestMenu {
    val menu = remember { SuggestMenu() }
    val ctx = LocalContext.current
    menu.target?.let { t ->
        val first = remember { FocusRequester() }
        fun close() { menu.target = null }
        Dialog(onDismissRequest = { close() }) {
            Column(
                Modifier.freshPress().width(460.dp).background(Fav.surface, RoundedCornerShape(20.dp)).padding(24.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text(t.title, style = MaterialTheme.typography.titleLarge, color = Fav.text, maxLines = 2)
                val w = Modifier.width(380.dp)
                FavButton("افتح", { close(); t.open() }, w.focusRequester(first), icon = Icons.Filled.OpenInFull, primary = true)
                t.pin?.let { p -> PinButton(p, w) }
                FavButton("لا تقترح لي هذا", {
                    close()
                    SiteMarks.ignore(t.key, true, t.title)
                    Toast.makeText(ctx.applicationContext, "ما عاد يطلع لك في الاقتراحات. ترجّعه من الإعدادات", Toast.LENGTH_SHORT).show()
                    onGone()
                }, w, icon = Icons.Filled.NotInterested, sub = "يبقى في المكتبة والبحث")
            }
            LaunchedEffect(Unit) { delay(60); first.tryFocus() }
        }
    }
    return menu
}

/** Pins / unpins one thing as a row of his («صفوفي»). */
@Composable
fun PinButton(r: MyRow, modifier: Modifier = Modifier, dense: Boolean = false) {
    val rows by MyRows.rows.collectAsState()
    val ctx = LocalContext.current
    val on = rows.any { it.id == r.id }
    FavButton(if (on) "شيله من صفوفي" else "ثبّته صف عندي", {
        if (!MyRows.toggle(r)) Toast.makeText(ctx.applicationContext, "وصلت الحد (${MyRows.MAX} صف). شيل صف من «صفوفي» أول", Toast.LENGTH_SHORT).show()
    }, modifier, icon = Icons.Filled.PushPin, dense = dense)
}

/** «اللي ما تبغاه يُقترح»: everything he turned away, each with its way back. */
@Composable
fun IgnoredDialog(close: () -> Unit) {
    val marks by SiteMarks.state.collectAsState()
    val lib by Graph.library.snapshot.collectAsState()
    val list = remember(marks.ignored, lib) {
        val works = lib.works.associateBy { "w:" + it.key }; val people = lib.performers.associateBy { "p:" + it.id }; val found = lib.suggestions.associateBy { "s:" + it.id }
        marks.ignored.toList().asReversed().map { k ->
            k to (works[k]?.t ?: people[k]?.name ?: found[k]?.name)?.ifBlank { null }.let { it ?: SiteMarks.ignoredTitle(k) }.ifBlank { "شي ما عاد موجود في مكتبتك" }
        }
    }
    val back = remember { FocusRequester() }
    Dialog(onDismissRequest = close) {
        Column(Modifier.width(560.dp).background(Fav.surface, RoundedCornerShape(20.dp)).padding(24.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("ما تبغاه يُقترح (${list.size})", style = MaterialTheme.typography.titleLarge, color = Fav.text)
            Text("اضغط على واحد يرجع للاقتراحات.", style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
            LazyColumn(Modifier.weight(1f, fill = false).fillMaxWidth(), contentPadding = PaddingValues(6.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                items(list, key = { it.first }) { (k, name) ->
                    FavButton(name, { back.tryFocus(); SiteMarks.ignore(k, false) }, Modifier.fillMaxWidth(), icon = Icons.AutoMirrored.Filled.Undo, dense = true,
                        sub = when (k.take(2)) { "p:" -> "ممثلة"; "s:" -> "مقترحة في اكتشف"; else -> "عمل" })
                }
            }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                FavButton("رجوع", close, Modifier.focusRequester(back), dense = true)
                if (list.isNotEmpty()) FavButton("رجّع الكل", { list.forEach { SiteMarks.ignore(it.first, false) }; close() }, dense = true)
            }
        }
        LaunchedEffect(Unit) { delay(60); back.tryFocus() }
    }
}
