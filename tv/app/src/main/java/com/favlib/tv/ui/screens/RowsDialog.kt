package com.favlib.tv.ui.screens

import androidx.compose.foundation.layout.offset
import androidx.compose.ui.Alignment
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.components.panel
import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.SmartLists
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.watch.MyRow
import com.favlib.tv.watch.MyRows
import com.favlib.tv.watch.RowKind
import com.favlib.tv.watch.SavedView
import com.favlib.tv.watch.WatchLocalPrefs
import com.favlib.tv.watch.isMinorBirth
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.withContext

/** What can be pinned of one kind, the likeliest first. */
private fun options(kind: RowKind, lib: LibrarySnapshot, views: List<SavedView>): List<Choice> = when (kind) {
    RowKind.PERFORMER -> lib.performers.filter { !isMinorBirth(it.birth) && it.name.isNotBlank() }
        .sortedWith(compareByDescending<com.favlib.tv.data.Performer> { it.fav }.thenByDescending { it.rating }.thenBy { it.name }).take(300).map { Choice(it.id, it.name) }
    RowKind.STUDIO -> top(lib.works.map { it.s })
    RowKind.TAG -> top(lib.works.flatMap { it.tg })
    RowKind.SMART -> SmartLists.of(lib).map { Choice(it.id, "${it.name}   ${it.count.coerceAtLeast(it.ids.size)}") }
    RowKind.VIEW -> views.map { Choice(it.name, it.name) }
}
private fun top(l: List<String>) = l.map { it.trim() }.filter { it.isNotEmpty() }.groupingBy { it }.eachCount().entries.sortedByDescending { it.value }.take(200).map { Choice(it.key, "${it.key}   ${it.value}") }

private fun title(r: MyRow, lib: LibrarySnapshot): String = when (RowKind.of(r.kind)) {
    RowKind.PERFORMER -> lib.performers.firstOrNull { it.id == r.ref }?.name ?: r.title
    RowKind.SMART -> SmartLists.find(lib, r.ref)?.name ?: r.title
    RowKind.TAG -> "#" + r.ref
    else -> r.ref
}

/** «صفوفي»: add, order, choose where each shows, remove. */
@Composable
fun RowsDialog(close: () -> Unit) {
    val rows by MyRows.rows.collectAsState()
    val lib by Graph.library.snapshot.collectAsState()
    val views by WatchLocalPrefs.views.collectAsState()
    val ctx = LocalContext.current
    val add = remember { FocusRequester() }
    var kind by remember { mutableStateOf<RowKind?>(null) }
    var choosing by remember { mutableStateOf(false) }

    kind?.let { k ->
        val list by produceState<List<Choice>?>(null, k, lib, views) { value = withContext(Dispatchers.Default) { options(k, lib, views) } }
        val l = list
        when {
            l == null -> Unit
            l.isEmpty() -> LaunchedEffect(k) {
                Toast.makeText(ctx.applicationContext, when (k) {
                    RowKind.VIEW -> "ما حفظت عروض للحين. احفظ واحد من «فلترة» في المشاهدة"
                    RowKind.SMART -> "ما وصلت قوائم من جوالك للحين"
                    else -> "ما فيه شي تختاره هنا"
                }, Toast.LENGTH_SHORT).show()
                kind = null
            }
            else -> ChoiceDialog("اختر ${k.title}", l, "", null, onPick = { c ->
                kind = null; choosing = false
                if (c != null) MyRows.add(MyRow(k.id, c.id, c.label.substringBefore("   ")))
            }, onDismiss = { kind = null })
        }
        if (l == null || l.isNotEmpty()) return
    }

    Dialog(onDismissRequest = close, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.panel(760.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text("صفوفي", style = FavType.section, color = Fav.text)
            Text("تطلع أول شي في الرئيسية وفي «لك». أي صف فاضي ينخفي من نفسه.", style = FavType.meta, color = Fav.muted)
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                FavButton(if (choosing) "إلغاء" else "أضف صف", {
                    if (!choosing && rows.size >= MyRows.MAX) Toast.makeText(ctx.applicationContext, "وصلت الحد (${MyRows.MAX} صف)", Toast.LENGTH_SHORT).show() else choosing = !choosing
                }, Modifier.focusRequester(add), icon = Icons.Filled.Add, primary = true, dense = true)
                if (choosing) for (k in RowKind.entries) FavChip(k.title, false, { kind = k }, dense = true)
            }
            LazyColumn(Modifier.weight(1f, fill = false).fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(18.dp)) {
                items(rows, key = { it.id }) { r ->
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Bottom) {
                            Text(title(r, lib), style = FavType.cardTitle, color = Fav.text, maxLines = 1)
                            Text(RowKind.of(r.kind)?.title.orEmpty(), style = FavType.meta, color = Fav.muted, maxLines = 1)
                        }
                        Row(Modifier.offset(x = (-11).dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                            FavChip("الرئيسية", r.home, { MyRows.update(r.copy(home = !r.home)) }, dense = true)
                            FavChip("المشاهدة", r.watch, { MyRows.update(r.copy(watch = !r.watch)) }, dense = true)
                            FavButton("", { MyRows.move(r.id, -1) }, icon = Icons.Filled.KeyboardArrowUp, dense = true)
                            FavButton("", { MyRows.move(r.id, 1) }, icon = Icons.Filled.KeyboardArrowDown, dense = true)
                            FavButton("شيله", { add.tryFocus(); MyRows.remove(r.id) }, icon = Icons.Filled.Delete, dense = true)
                        }
                    }
                }
            }
            FavButton("تم", close, dense = true)
        }
        LaunchedEffect(Unit) { delay(60); add.tryFocus() }
    }
}
