package com.favlib.tv.ui

import com.favlib.tv.ui.theme.FavType
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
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
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.data.LibrarySnapshot
import com.favlib.tv.data.Work
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.ScrollRow
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.watch.Ask
import com.favlib.tv.watch.AskParser
import com.favlib.tv.watch.AskSearch
import com.favlib.tv.watch.AskWords
import kotlinx.coroutines.delay
import java.time.LocalDate

/** The sentence he typed or said, with the filters he took off again; null = plain words, searched as before. Off the main thread. */
fun askOf(text: String, dropped: String, lib: LibrarySnapshot): Ask? {
    if (text.isBlank()) return null
    val a = AskParser.parse(text, AskWords.of(lib))
    if (!a.sentence) return null
    return a.without(dropped.split('\n').filter { it.isNotEmpty() })
}

fun askSearch(lib: LibrarySnapshot): AskSearch {
    val found = com.favlib.tv.sites.SiteNews.state.value.found
    val cloud = com.favlib.tv.cloud.Cloud.state.value.works
    val done = Graph.watch.history.value.values.filter { it.done }.mapNotNullTo(HashSet()) { it.item.workKey }
    return AskSearch(lib, LocalDate.now(), quality = { w: Work -> maxOf(found[w.key]?.q ?: 0, cloud[w.key]?.maxOfOrNull { it.height } ?: 0) }, seen = { it.seen || it.key in done })
}

/** «فهمت:» and what was understood; OK on one takes it off. */
@Composable
fun AskChips(ask: Ask, modifier: Modifier = Modifier, drop: (String) -> Unit) {
    val chips = ask.chips { id -> Graph.library.performer(id)?.name }
    val first = remember { FocusRequester() }
    var removed by remember { mutableStateOf(0) }
    // the chip under the focus is gone: the first one that is left takes it
    LaunchedEffect(removed) { if (removed > 0) { delay(60); first.tryFocus() } }
    ScrollRow(modifier.padding(top = 8.dp), spacing = 2.dp) {
        Text(if (chips.isEmpty()) "شلت كل الفلاتر" else "فهمت:", style = FavType.meta, color = Fav.muted, modifier = Modifier.align(Alignment.CenterVertically))
        chips.forEachIndexed { i, c ->
            FavChip(c.label, true, line = false, onClick = { drop(c.key); removed++ }, modifier = if (i == 0) Modifier.focusRequester(first) else Modifier, icon = Icons.Filled.Close, dense = true)
        }
    }
}
