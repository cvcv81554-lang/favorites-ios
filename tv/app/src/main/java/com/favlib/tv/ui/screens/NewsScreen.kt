@file:OptIn(ExperimentalTvMaterial3Api::class)

package com.favlib.tv.ui.screens

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CloudOff
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.style.TextDirection
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.tv.material3.Border
import androidx.tv.material3.ClickableSurfaceDefaults
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Surface
import androidx.tv.material3.Text
import com.favlib.tv.data.Performer
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavButton
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.InitialFocus
import com.favlib.tv.ui.components.QrCode
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.news.NewsItem
import com.favlib.tv.ui.news.NewsRepo
import com.favlib.tv.ui.rememberDerived
import com.favlib.tv.ui.rememberSnapshot
import com.favlib.tv.ui.theme.Fav
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

@Composable
fun NewsScreen(nav: AppNav) {
    val context = LocalContext.current.applicationContext
    val state by NewsRepo.state.collectAsState()
    val snap by rememberSnapshot()
    var personal by rememberSaveable { mutableStateOf(true) }
    val articles = remember(state.items) {
        val release = listOf("new scene", "latest scene", "new release", "new video", "new movie", "stars in", "drops new", "new title", "scene debut")
        state.items.filterNot { item ->
            val t = item.title.lowercase()
            release.any { it in t } && "interview" !in t && "award" !in t && "retire" !in t && "podcast" !in t && "comeback" !in t
        }.distinctBy { it.title.trim().lowercase() }
    }
    val matches by rememberDerived(snap, articles) { x -> NewsRepo.matches(articles, x.snap.performers) }
    val items = if (personal) articles.filter { matches?.containsKey(it.link) == true } else articles
    val scope = rememberCoroutineScope()
    val mem = rememberFocusMemory()
    val firstFocus = remember { FocusRequester() }
    val refreshFocus = remember { FocusRequester() }
    var focusedLink by rememberSaveable { mutableStateOf("") }
    var shownLink by remember { mutableStateOf(focusedLink) }
    // Story opened with OK (reader dialog); by link so a refresh does not hold a stale item.
    var readingLink by remember { mutableStateOf<String?>(null) }

    // Load (cache first), then refresh every 6 h while the screen stays open.
    LaunchedEffect(Unit) {
        while (true) {
            NewsRepo.load(context)
            delay(NewsRepo.TTL_MS)
        }
    }
    // Debounce the detail panel so fast D-pad scrolling does not build a QR per row.
    LaunchedEffect(focusedLink) { delay(180); shownLink = focusedLink }
    InitialFocus(mem, if (items.isEmpty()) refreshFocus else firstFocus, ready = state.cacheRead)

    val m = matches ?: emptyMap()
    val shown = items.firstOrNull { it.link == shownLink } ?: items.firstOrNull()

    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth().padding(start = Dims.padH, end = Dims.padH, top = Dims.padTop),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Column(Modifier.weight(1f)) {
                Text("الأخبار", style = MaterialTheme.typography.headlineMedium, color = Fav.text)
                // RLM first: the line starts with Latin but must read right to left.
                val sub = when {
                    state.loading -> "يحدّث…"
                    state.fetchedAt > 0 -> "\u200FXBIZ و AVN · آخر تحديث ${Fmt.ago(state.fetchedAt)}"
                    else -> "\u200FXBIZ و AVN"
                }
                Text(sub, style = MaterialTheme.typography.bodySmall, color = Fav.muted)
            }
            FavButton(if (personal) "عرض الكل" else "ممثلاتي بس", { personal = !personal })
            FavButton(
                "حدّث", { scope.launch { NewsRepo.load(context, force = true) } },
                Modifier.focusRequester(refreshFocus), icon = Icons.Filled.Refresh, enabled = !state.loading,
            )
        }
        if (state.error != null && items.isNotEmpty()) {
            Text(
                state.error ?: "", style = MaterialTheme.typography.bodySmall, color = Fav.rose,
                modifier = Modifier.padding(start = Dims.padH, top = 4.dp),
            )
        }
        Spacer(Modifier.height(12.dp))
        when {
            personal && items.isEmpty() && matches != null && articles.isNotEmpty() -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text("ما فيه أخبار جديدة عن ممثلاتك. جرّب عرض الكل.", color = Fav.muted)
            }
            items.isEmpty() && state.error != null -> Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                EmptyState(
                    Icons.Filled.CloudOff, "ما وصلت الأخبار", state.error ?: "",
                    actionLabel = "حاول مرة ثانية", onAction = { scope.launch { NewsRepo.load(context, force = true) } },
                )
            }
            items.isEmpty() -> Column(Modifier.padding(horizontal = Dims.padH), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                repeat(5) { Box(Modifier.fillMaxWidth(0.6f).height(64.dp).background(Fav.surface, RoundedCornerShape(10.dp))) }
            }
            else -> Row(Modifier.fillMaxSize()) {
                LazyColumn(
                    Modifier.weight(1f).fillMaxHeight(),
                    contentPadding = PaddingValues(start = Dims.padH, end = 16.dp, bottom = 40.dp, top = 4.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    items(items, key = { it.link }) { item ->
                        val hits = m[item.link] ?: emptyList()
                        NewsRow(
                            item, hits,
                            modifier = (if (item === items.first()) Modifier.focusRequester(firstFocus) else Modifier)
                                .focusKey(mem, item.link)
                                .onFocusChanged { if (it.isFocused) focusedLink = item.link },
                            onClick = { readingLink = item.link },
                        )
                    }
                }
                if (shown != null) NewsDetail(shown, m[shown.link] ?: emptyList(), nav)
            }
        }
    }

    val reading = readingLink?.let { l -> items.firstOrNull { it.link == l } }
    if (reading != null) {
        NewsReader(
            reading, m[reading.link] ?: emptyList(),
            onPerformer = { id -> readingLink = null; nav.performer(id) },
            onDismiss = { readingLink = null },
        )
    }
}

private fun sourceLine(item: NewsItem): String = Fmt.meta(item.source, if (item.date > 0) Fmt.ago(item.date) else "")

@Composable
private fun NewsRow(item: NewsItem, hits: List<Performer>, modifier: Modifier, onClick: () -> Unit) {
    val highlighted = hits.isNotEmpty()
    Surface(
        onClick = onClick,
        modifier = modifier.fillMaxWidth(),
        shape = ClickableSurfaceDefaults.shape(RoundedCornerShape(10.dp)),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = if (highlighted) Fav.wine else Fav.surface,
            contentColor = Fav.text,
            focusedContainerColor = Fav.surface2,
            focusedContentColor = Fav.text,
            pressedContainerColor = Fav.surface2,
            pressedContentColor = Fav.text,
        ),
        border = ClickableSurfaceDefaults.border(
            focusedBorder = Border(BorderStroke(3.dp, Fav.gold), shape = RoundedCornerShape(10.dp)),
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1.03f),
    ) {
        Column(Modifier.padding(horizontal = 16.dp, vertical = 10.dp)) {
            Text(item.title, style = newsStyle(MaterialTheme.typography.titleMedium), maxLines = 2, overflow = TextOverflow.Ellipsis)
            Spacer(Modifier.height(3.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(sourceLine(item), style = MaterialTheme.typography.bodySmall, color = Fav.muted)
                if (highlighted) {
                    Text(
                        "  ·  فيها: " + hits.take(2).joinToString("، ") { it.name },
                        style = MaterialTheme.typography.bodySmall, color = Fav.rose, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
    }
}

/**
 * News comes in English or Arabic. The paragraph direction follows the text itself (an English summary is laid
 * out LTR, so a sentence never ends with ".word" at the line start), while every line keeps the screen's
 * start edge (right in the RTL app) so the column stays aligned.
 */
@Composable
private fun newsStyle(base: TextStyle): TextStyle {
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    return base.copy(textDirection = TextDirection.Content, textAlign = if (rtl) TextAlign.Right else TextAlign.Left)
}

/** End-side panel: the focused story with a QR so he can open it on the phone. */
@Composable
private fun NewsDetail(item: NewsItem, hits: List<Performer>, nav: AppNav) {
    Column(
        Modifier.width(300.dp).fillMaxHeight().padding(end = Dims.padH, bottom = 24.dp)
            .background(Fav.surface, RoundedCornerShape(14.dp)).padding(18.dp),
    ) {
        Text(sourceLine(item), style = MaterialTheme.typography.labelMedium, color = Fav.muted)
        Spacer(Modifier.height(4.dp))
        Text(item.title, style = newsStyle(MaterialTheme.typography.titleMedium), color = Fav.text, maxLines = 3, overflow = TextOverflow.Ellipsis)
        if (item.summary.isNotEmpty()) {
            Spacer(Modifier.height(6.dp))
            Text(item.summary, style = newsStyle(MaterialTheme.typography.bodySmall), color = Fav.muted, maxLines = 4, overflow = TextOverflow.Ellipsis)
        }
        Spacer(Modifier.height(12.dp))
        Row(verticalAlignment = Alignment.CenterVertically) {
            QrCode(item.link, 116.dp)
            Spacer(Modifier.width(12.dp))
            Text("صوّر الرمز وافتح الخبر في جوالك", style = MaterialTheme.typography.bodySmall, color = Fav.muted)
        }
        for (p in hits.take(2)) {
            Spacer(Modifier.height(10.dp))
            FavButton("ملف ${p.name}", { nav.performer(p.id) }, icon = Icons.Filled.Person)
        }
        Spacer(Modifier.size(1.dp))
    }
}

/** Full story on OK: whole title and summary, a big QR to open it on the phone, and her profile when she is in the library. */
@Composable
private fun NewsReader(item: NewsItem, hits: List<Performer>, onPerformer: (String) -> Unit, onDismiss: () -> Unit) {
    val back = remember { FocusRequester() }
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Row(
            Modifier.width(820.dp).background(Fav.surface, RoundedCornerShape(16.dp)).padding(28.dp),
        ) {
            Column(Modifier.weight(1f)) {
                Text(sourceLine(item), style = MaterialTheme.typography.bodyMedium, color = Fav.muted)
                Spacer(Modifier.height(6.dp))
                Text(item.title, style = newsStyle(MaterialTheme.typography.headlineSmall), color = Fav.text, maxLines = 3, overflow = TextOverflow.Ellipsis)
                if (item.summary.isNotEmpty()) {
                    Spacer(Modifier.height(12.dp))
                    // The feed keeps up to 500 chars: about 8 lines here; the cap only guards the 540 dp height.
                    Text(item.summary, style = newsStyle(MaterialTheme.typography.bodyMedium), color = Fav.text.copy(alpha = 0.88f), maxLines = 9, overflow = TextOverflow.Ellipsis)
                }
                Spacer(Modifier.height(18.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    FavButton("رجوع", onDismiss, Modifier.focusRequester(back), icon = Icons.AutoMirrored.Filled.ArrowBack)
                    for (p in hits.take(2)) {
                        FavButton("ملف ${p.name}", { onPerformer(p.id) }, icon = Icons.Filled.Person, primary = true)
                    }
                }
            }
            Spacer(Modifier.width(24.dp))
            Column(Modifier.width(220.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                QrCode(item.link, 220.dp)
                Spacer(Modifier.height(10.dp))
                Text("صوّر الرمز وافتح الخبر في جوالك", style = MaterialTheme.typography.bodySmall, color = Fav.muted, textAlign = TextAlign.Center)
            }
        }
    }
    LaunchedEffect(Unit) { withFrameNanos { }; back.tryFocus() }
}
