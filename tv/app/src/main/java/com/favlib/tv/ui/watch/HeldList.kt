package com.favlib.tv.ui.watch

import android.view.KeyEvent
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.components.FocusMemory
import com.favlib.tv.ui.components.KeepFocus
import com.favlib.tv.watch.BrowseEntry
import com.favlib.tv.watch.ListHold
import com.favlib.tv.watch.Steady

/** Whether he is, or was, among the cards of a list. [auto]: the page puts the focus on its first card itself, only his own ▲ ▼ ◀ ▶ count. */
class Among(start: Boolean, val auto: Boolean) {
    var now by mutableStateOf(false)
    var ever by mutableStateOf(start)
    val moving: Boolean get() = ever || (now && !auto)
}

/** [start]: he comes back to a card of it. A new [key] = another choice, a new order. */
@Composable
fun rememberAmong(key: Any?, start: Boolean = false, auto: Boolean = false): Among =
    remember(key) { Among(start, auto) }.also { a -> SideEffect { if (a.moving) a.ever = true } }

fun Modifier.among(a: Among): Modifier = onFocusChanged { a.now = it.hasFocus }.onPreviewKeyEvent { e ->
    if (a.auto && e.type == KeyEventType.KeyDown && e.nativeKeyEvent.keyCode in KeyEvent.KEYCODE_DPAD_UP..KeyEvent.KEYCODE_DPAD_RIGHT) a.ever = true
    false
}

/** A page of [Among.auto]: until he moves, the focus stays on the first card when better results come before it. [cards]: how its keys start. */
@Composable
fun StayFirst(among: Among, list: Any?, mem: FocusMemory, first: FocusRequester, cards: String) {
    LaunchedEffect(list) {
        if (among.moving || !mem.here || mem.current?.startsWith(cards) != true) return@LaunchedEffect
        withFrameNanos { }
        first.tryFocus()
    }
}

/** [new] by the rule of [ListHold], and the focus stays in its place when his card goes away. For the pages without a «نتايج جديدة». */
@Composable
internal fun rememberHeld(new: List<BrowseEntry>, key: Any?, among: Among, mem: FocusMemory, hidden: Set<String> = emptySet()): List<BrowseEntry> {
    val hold = remember(key) { ListHold() }
    val moving = among.moving
    val l = remember(new, key, moving) { hold.take(new, moving, hidden = hidden) }
    KeepFocus(mem, remember(l) { l.map { "e:" + it.id } })
    return l
}

/** A list of his library ([Steady]): an update that arrives while he is among the cards moves none of them. */
@Composable
fun <T> rememberSteady(new: List<T>?, key: Any?, among: Among, mem: FocusMemory, id: (T) -> String, focus: (T) -> String = id): List<T>? {
    val last = remember(key) { arrayOf<List<T>?>(null) }
    val moving = among.moving
    val l = remember(new, key) { (if (new == null) null else if (moving) Steady.order(last[0].orEmpty(), new, id) else new).also { if (it != null) last[0] = it } }
    KeepFocus(mem, remember(l) { l.orEmpty().map(focus) })
    return l
}
