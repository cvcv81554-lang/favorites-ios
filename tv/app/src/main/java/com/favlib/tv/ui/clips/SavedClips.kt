package com.favlib.tv.ui.clips

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.BookmarkBorder
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.foundation.focusGroup
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import com.favlib.tv.ui.components.tryFocus
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import com.favlib.tv.clips.ClipDeck
import com.favlib.tv.clips.ClipGroups
import com.favlib.tv.clips.ClipSession
import com.favlib.tv.clips.ClipTab
import com.favlib.tv.clips.Clips
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.BackToTabs
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.EmptyState
import com.favlib.tv.ui.components.FavChip
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.ui.components.InitialFocus
import com.favlib.tv.ui.components.PageScroll
import com.favlib.tv.ui.components.Shelf
import com.favlib.tv.ui.components.StageFocus
import com.favlib.tv.ui.components.StageFollower
import com.favlib.tv.ui.components.enterAtStart
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.components.follow
import com.favlib.tv.ui.components.rememberFocusMemory
import com.favlib.tv.ui.components.rememberRowStart
import com.favlib.tv.ui.components.rowStart
import com.favlib.tv.ui.openClipLine
import com.favlib.tv.ui.rememberSnapshot
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Kept while the app lives: how he likes them grouped. */
private object SavedBy { var by = ClipGroups.By.WHO }

/** «المحفوظة»: what he saved, in groups that make themselves; OK plays the group from that clip on. */
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class, androidx.compose.ui.ExperimentalComposeUiApi::class)
@Composable
internal fun SavedClips(nav: AppNav, tabs: @Composable (Modifier, FocusRequester) -> Unit, fromTabs: Boolean, onAll: () -> Unit) {
    val ctx = LocalContext.current
    val snap by rememberSnapshot()
    val phone = rememberPhoneClips()
    val marks by remember { Clips.repo(ctx) }.marks.collectAsState()
    val saved = remember(marks) { marks.filterValues { it.save }.keys.toSet() }
    var by by remember { mutableStateOf(SavedBy.by) }
    val shelves by produceState<List<ClipDeck.Shelf>?>(null, snap, phone, saved, by) {
        value = withContext(Dispatchers.Default) { ClipDeck.saved(clipInput(snap, phone, marks, ClipTab.SAVED), by) }
    }
    val byId = remember(snap) { snap.performers.associateBy { it.id } }
    val mem = rememberFocusMemory()
    val first = remember { FocusRequester() }
    val tabFocus = remember { FocusRequester() }
    val kinds = rememberRowStart()
    val stage = remember { StageFocus() }
    var inside by remember { mutableStateOf(false) }
    val list = rememberLazyListState()
    val l = shelves
    InitialFocus(mem, if (fromTabs) tabFocus else first, ready = l != null)
    StageFollower(stage, l?.firstOrNull()?.clips?.firstOrNull()?.thumb.orEmpty())
    BackToTabs(inside, tabFocus) { list.scrollToItem(0) }
    Column(Modifier.fillMaxSize()) {
        Box(Modifier.fillMaxWidth().padding(top = 27.dp), contentAlignment = Alignment.TopCenter) {
            // straight down to the kinds: the nearest thing under a tab is a card
            tabs(Modifier.onPreviewKeyEvent { e -> e.type == KeyEventType.KeyDown && e.nativeKeyEvent.keyCode == android.view.KeyEvent.KEYCODE_DPAD_DOWN && !l.isNullOrEmpty() && kinds.requester.tryFocus() }, tabFocus)
        }
        if (l == null) return@Column
        if (l.isEmpty()) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                EmptyState(Icons.Filled.BookmarkBorder, "ما حفظت أي مقطع", "وقّف أي مقطع واضغط «احفظ» عشان يطلع هنا.", actionLabel = "اعرض الكل", onAction = onAll, actionFocus = first)
            }
            return@Column
        }
        // ◀ ▶ at the end of a short shelf stay there
        Column(Modifier.fillMaxSize().onFocusChanged { inside = it.hasFocus }.focusProperties { exit = { d -> if (d == FocusDirection.Left || d == FocusDirection.Right) FocusRequester.Cancel else FocusRequester.Default } }.focusGroup()) {
            Row(Modifier.padding(start = Dims.start, top = 12.dp).enterAtStart(kinds), horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                for (k in ClipGroups.By.entries) FavChip(k.title, k == by, { by = k; SavedBy.by = k }, (if (k == by) Modifier.rowStart(kinds) else Modifier).focusKey(mem, "by:${k.name}"), dense = true)
            }
            CompositionLocalProvider(androidx.compose.foundation.gestures.LocalBringIntoViewSpec provides PageScroll) {
                LazyColumn(Modifier.fillMaxSize(), state = list, contentPadding = PaddingValues(bottom = 48.dp)) {
                    items(l, key = { by.name + ":" + it.id }) { g ->
                        Shelf(g.title, g.clips, { it.id }, subtitle = Fmt.count(g.clips.size.toLong(), "مقطع واحد", "مقطعين", "مقاطع", "مقطع")) { c ->
                            ClipCard(
                                // the shelf has her name already
                                c, if (by == ClipGroups.By.WHO && g.id.isNotEmpty()) emptyMap() else byId, { nav.openClipLine(ClipSession.Strip(from(g.clips, c), g.title)) },
                                (if (c === l.first().clips.first()) Modifier.focusRequester(first) else Modifier).focusKey(mem, "${by.name}:${g.id}:${c.id}").follow(stage, c.thumb),
                            )
                        }
                    }
                }
            }
        }
    }
}

/** [l] from [c] on, then what stands before it. */
internal fun <T> from(l: List<T>, c: T): List<T> = l.indexOf(c).coerceAtLeast(0).let { l.drop(it) + l.take(it) }
