package com.favlib.tv.ui.watch

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Search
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
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.data.Graph
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.watch.WatchCache
import com.favlib.tv.watch.WatchFeed
import kotlinx.coroutines.delay

/** Text search across all add-ons. Shows your performers' results first, with a switch to everything. */
@Composable
fun WatchSearchScreen(query: String, nav: AppNav) {
    val ctx = LocalContext.current
    val initial = query.trim()
    var text by remember { mutableStateOf(initial) }
    var submitted by remember { mutableStateOf(initial) }
    var result by remember { mutableStateOf<WatchFeed.SearchResult?>(null) }
    var searching by remember { mutableStateOf(false) }
    var showAll by remember { mutableStateOf(false) }
    val history by Graph.watch.history.collectAsState()
    val addons by Graph.watch.addons.collectAsState()
    val hasAddons = addons.any { it.on }
    val fieldFocus = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current

    LaunchedEffect(submitted) {
        WatchFeed.attach(ctx)
        result = null
        if (submitted.isNotBlank() && hasAddons) {
            searching = true
            try { result = WatchFeed.search(submitted) } finally { searching = false }
        }
    }
    LaunchedEffect(Unit) {
        delay(80)
        fieldFocus.tryFocus()
        if (initial.isEmpty()) keyboard?.show()
    }

    fun submit() {
        val q = text.trim()
        if (q.isNotEmpty()) { submitted = q; showAll = false }
        keyboard?.hide()
    }

    val r = result
    val shown = remember(r, showAll) {
        when {
            r == null -> emptyList()
            showAll || r.mine.isEmpty() -> r.all
            else -> r.mine
        }.distinctBy { it.key }
    }
    val status = when {
        !hasAddons -> "أضف إضافاتك من جوالك وزامن"
        submitted.isBlank() -> "اكتب اسم ممثلة أو عمل واضغط «ابحث»"
        searching -> "أدوّر في كل إضافاتك…"
        r == null -> ""
        r.all.isEmpty() -> "ما فيه نتائج لـ«$submitted»"
        r.mine.isEmpty() -> "ما لقيت ممثلاتك في النتائج — هذي كل النتائج"
        else -> "${shown.size} نتيجة"
    }

    Column(Modifier.fillMaxSize().background(Fav.bg).padding(top = 32.dp)) {
        Row(Modifier.padding(horizontal = 48.dp), verticalAlignment = Alignment.CenterVertically) {
            SearchField(
                value = text,
                onChange = { text = it },
                onSearch = { submit() },
                modifier = Modifier.weight(1f).focusRequester(fieldFocus),
            )
            Spacer(Modifier.width(14.dp))
            FavButton("ابحث", { submit() }, icon = Icons.Filled.Search, primary = true)
        }
        Spacer(Modifier.height(12.dp))
        Row(Modifier.padding(horizontal = 48.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            if (status.isNotEmpty()) Text(status, style = MaterialTheme.typography.bodyLarge, color = Fav.muted)
            if (r != null && r.mine.isNotEmpty() && r.all.size > r.mine.size) {
                FavChip("ممثلاتي (${r.mine.size})", onClick = { showAll = false }, selected = !showAll)
                FavChip("كل النتائج (${r.all.size})", onClick = { showAll = true }, selected = showAll)
            }
        }
        LazyVerticalGrid(
            columns = GridCells.Fixed(3),
            modifier = Modifier.fillMaxWidth().weight(1f),
            contentPadding = PaddingValues(horizontal = 48.dp, vertical = 18.dp),
            horizontalArrangement = Arrangement.spacedBy(24.dp),
            verticalArrangement = Arrangement.spacedBy(24.dp),
        ) {
            items(shown, key = { it.key }) { item ->
                WatchCard(
                    item = item,
                    onClick = { WatchCache.put(item); nav.watchItem(item.key) },
                    seen = isSeen(item, history),
                    progress = history[item.key],
                )
            }
        }
    }
}

@Composable
private fun SearchField(value: String, onChange: (String) -> Unit, onSearch: () -> Unit, modifier: Modifier = Modifier) {
    var focused by remember { mutableStateOf(false) }
    val shape = RoundedCornerShape(14.dp)
    BasicTextField(
        value = value,
        onValueChange = onChange,
        singleLine = true,
        textStyle = TextStyle(color = Fav.text, fontSize = 22.sp, fontFamily = Fav.plex),
        cursorBrush = SolidColor(Fav.gold),
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { onSearch() }),
        modifier = modifier
            .onFocusChanged { focused = it.isFocused }
            .clip(shape)
            .background(Fav.surface2)
            .border(if (focused) 3.dp else 1.dp, if (focused) Fav.gold else Fav.line, shape)
            .padding(horizontal = 20.dp, vertical = 14.dp),
        decorationBox = { inner ->
            Box {
                if (value.isEmpty()) Text("اكتب اسم ممثلة أو عمل…", style = MaterialTheme.typography.titleMedium, color = Fav.muted)
                inner()
            }
        },
    )
}
