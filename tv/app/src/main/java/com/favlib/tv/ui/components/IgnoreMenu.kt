package com.favlib.tv.ui.components

import com.favlib.tv.ui.theme.FavType
import android.widget.Toast
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PushPin
import androidx.compose.material.icons.automirrored.filled.Undo
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.sites.SiteMarks
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.watch.MyRow
import com.favlib.tv.watch.MyRows
import kotlinx.coroutines.delay

/** Pins / unpins one thing as a row of his («صفوفي»). */
@Composable
fun PinButton(r: MyRow, modifier: Modifier = Modifier, dense: Boolean = false, brief: Boolean = false) {
    val rows by MyRows.rows.collectAsState()
    val ctx = LocalContext.current
    val on = rows.any { it.id == r.id }
    FavButton(com.favlib.tv.ui.menus.Say.pin(on, her = r.kind != com.favlib.tv.watch.RowKind.STUDIO.id && r.kind != com.favlib.tv.watch.RowKind.TAG.id), {
        if (!MyRows.toggle(r)) Toast.makeText(ctx.applicationContext, "وصلت الحد (${MyRows.MAX} صف). شيل صف من «صفوفي» أول", Toast.LENGTH_SHORT).show()
    }, modifier, icon = Icons.Filled.PushPin, iconTint = if (on) Fav.gold else null, dense = dense, brief = brief)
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
        Column(Modifier.panel(560.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("ما تبغاه يُقترح", style = FavType.section, color = Fav.text)
            Text("اضغط على واحد يرجع للاقتراحات.", style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
            androidx.compose.runtime.CompositionLocalProvider(LocalButtons provides ButtonLook.MENU) { LazyColumn(Modifier.weight(1f, fill = false).fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                items(list, key = { it.first }) { (k, name) ->
                    FavButton(name, { back.tryFocus(); SiteMarks.ignore(k, false) }, Modifier.fillMaxWidth(), icon = Icons.AutoMirrored.Filled.Undo, dense = true,
                        sub = when (k.take(2)) { "p:" -> "ممثلة"; "s:" -> "مقترحة في اكتشف"; else -> "عمل" })
                }
            } }
            Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                FavButton("رجوع", close, Modifier.focusRequester(back), dense = true)
                if (list.isNotEmpty()) FavButton("رجّع الكل", { list.forEach { SiteMarks.ignore(it.first, false) }; close() }, dense = true)
            }
        }
        LaunchedEffect(Unit) { delay(60); back.tryFocus() }
    }
}
