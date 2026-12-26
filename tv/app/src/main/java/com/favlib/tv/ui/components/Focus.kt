package com.favlib.tv.ui.components

import kotlinx.coroutines.delay
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.gestures.BringIntoViewSpec
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusDirection
import androidx.compose.runtime.DisposableEffect
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.composed
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import kotlinx.coroutines.launch

/**
 * Remembers which item had focus on a screen so Back from a detail screen lands on the same card.
 * Plain (non-snapshot) fields on purpose: moving focus must not recompose every card.
 */
class FocusMemory(val restoreKey: String?) {
    var current: String? = restoreKey
    val requester = FocusRequester()
    /** [current] has the focus right now. */
    internal var here = false
    /** The card that takes over from one that went away under the focus ([KeepFocus]). */
    internal var heir by mutableStateOf<String?>(null)
    internal val heirFocus = FocusRequester()

    /** Focuses the remembered item; false when there is none or it is not composed. */
    fun restore(): Boolean = restoreKey != null && runCatching { requester.requestFocus() }.isSuccess
}

private val focusMemorySaver = Saver<FocusMemory, String>(
    save = { it.current ?: "" },
    restore = { FocusMemory(it.ifEmpty { null }) },
)

@Composable
fun rememberFocusMemory(): FocusMemory = rememberSaveable(saver = focusMemorySaver) { FocusMemory(null) }

/** Tags a focusable item so [FocusMemory] can come back to it. Keys must be unique per screen. */
fun Modifier.focusKey(mem: FocusMemory?, key: String): Modifier {
    if (mem == null) return this
    var withReq = if (key == mem.restoreKey) this.focusRequester(mem.requester) else this
    if (key == mem.heir) withReq = withReq.focusRequester(mem.heirFocus)
    return withReq.onFocusChanged { if (it.isFocused) { mem.current = key; mem.here = true } else if (mem.current == key) mem.here = false }
}

/**
 * A list whose cards can go away while he is on them (hidden, watched, not hers after all): the focus goes to the card that is now
 * in that place. Without it Compose drops the focus and the next press starts from the top of the screen. [keys]: as in [focusKey].
 */
@Composable
fun KeepFocus(mem: FocusMemory, keys: List<String>) {
    val was = remember { arrayOf(keys) }
    // read while composing: the card is still there
    val heir = remember(keys) {
        val at = if (mem.here) was[0].indexOf(mem.current) else -1
        was[0] = keys
        if (at < 0 || keys.isEmpty() || mem.current in keys) null else keys[at.coerceAtMost(keys.lastIndex)]
    }
    LaunchedEffect(heir, keys) {
        if (heir == null) return@LaunchedEffect
        mem.heir = heir
        repeat(3) { withFrameNanos { }; if (mem.heirFocus.tryFocus()) return@LaunchedEffect }
    }
}

/**
 * For what a long press opens: the OK button is still held down then, and letting go of it would press the focused button.
 * OK does nothing here until it is pressed anew.
 */
fun Modifier.freshPress(): Modifier = composed {
    val armed = remember { booleanArrayOf(false) }
    onPreviewKeyEvent { e ->
        val ok = when (e.nativeKeyEvent.keyCode) {
            android.view.KeyEvent.KEYCODE_DPAD_CENTER, android.view.KeyEvent.KEYCODE_ENTER, android.view.KeyEvent.KEYCODE_NUMPAD_ENTER,
            android.view.KeyEvent.KEYCODE_BUTTON_A -> true
            else -> false
        }
        if (ok && e.type == KeyEventType.KeyDown && e.nativeKeyEvent.repeatCount == 0) armed[0] = true
        ok && !armed[0]
    }
}

/** Safe requestFocus (throws when the requester is not attached yet). */
fun FocusRequester.tryFocus(): Boolean = runCatching { requestFocus() }.isSuccess

/** True when the screen was come back to: hold its list until the data is there, else it clamps the saved scroll place. */
val FocusMemory.returning: Boolean get() = restoreKey != null

/**
 * Once [ready], restores remembered focus or focuses [initial]. The remembered card may sit in a row that is still
 * loading, so it gets half a second (unless the viewer moves first).
 */
@Composable
fun InitialFocus(mem: FocusMemory?, initial: FocusRequester?, ready: Boolean = true) {
    LaunchedEffect(ready) {
        if (!ready) return@LaunchedEffect
        withFrameNanos { }
        if (mem != null && mem.returning) repeat(5) {
            if (mem.restore()) return@LaunchedEffect
            delay(100)
            if (mem.current != mem.restoreKey) return@LaunchedEffect
        }
        initial?.tryFocus()
    }
}

/** When focus enters this block (e.g. a shelf), scroll the whole block into view, header included. */
@OptIn(ExperimentalFoundationApi::class)
@Composable
fun Modifier.bringIntoViewOnFocus(): Modifier {
    val requester = remember { BringIntoViewRequester() }
    val scope = rememberCoroutineScope()
    return this
        .bringIntoViewRequester(requester)
        .onFocusChanged { if (it.hasFocus) scope.launch { requester.bringIntoView() } }
}

/** A focus group that is always entered at [requester] (e.g. the selected tab or chip). */
@OptIn(ExperimentalComposeUiApi::class)
fun Modifier.enterAt(requester: FocusRequester): Modifier =
    this.focusProperties { enter = { requester } }.focusGroup()

/**
 * Where a row of controls is entered with the arrows: at one item of it (its first, or the chosen one), not at whatever stands
 * under the old focus. Coming back to a control by name ([FocusMemory]) is left alone.
 */
class RowStart { val requester = FocusRequester(); internal var there = 0 }

@Composable
fun rememberRowStart(): RowStart = remember { RowStart() }

/** The item [RowStart] stands for; one of the row at a time. */
fun Modifier.rowStart(s: RowStart): Modifier = composed {
    DisposableEffect(s) { s.there++; onDispose { s.there-- } }
    Modifier.focusRequester(s.requester)
}

@OptIn(ExperimentalComposeUiApi::class)
fun Modifier.enterAtStart(s: RowStart): Modifier = this.focusProperties {
    // an item scrolled away in a lazy row is not there to take the focus
    enter = { d -> if (s.there > 0 && d != FocusDirection.Enter) s.requester else FocusRequester.Default }
}.focusGroup()

/** ▲ anywhere in this row goes to [above]'s start: the search by distance sometimes took the row over it. */
fun Modifier.upTo(above: RowStart): Modifier = onPreviewKeyEvent { e ->
    e.type == KeyEventType.KeyDown && e.nativeKeyEvent.keyCode == android.view.KeyEvent.KEYCODE_DPAD_UP && above.there > 0 && above.requester.tryFocus()
}

/** Back inside a page's content goes up to its tabs first, with the list at its top. */
@Composable
fun BackToTabs(inside: Boolean, tabs: FocusRequester, toTop: suspend () -> Unit = {}) {
    val scope = rememberCoroutineScope()
    androidx.activity.compose.BackHandler(enabled = inside) { if (tabs.tryFocus()) scope.launch { toTop() } }
}

/**
 * How far a list scrolls for the focused item: only when it is not fully on screen (with some room around it).
 * The TV default moves the list on every arrow press to pin the item at 30% of the screen, which redrew the whole page
 * even when the next card was already visible, and slid a header away while its own buttons had the focus.
 */
@OptIn(ExperimentalFoundationApi::class)
object CalmScroll : BringIntoViewSpec {
    override fun calculateScrollDistance(offset: Float, size: Float, containerSize: Float): Float {
        val lead = containerSize * 0.08f
        val trail = containerSize * 0.12f   // the next card / the next shelf's title keeps showing
        val end = offset + size
        return when {
            size > containerSize - lead - trail || offset < lead -> offset - lead
            end > containerSize - trail -> end - (containerSize - trail)
            else -> 0f
        }
    }
}


/**
 * Up and down: what is whole on the screen stays where it is; anything else goes to the top, so the row before it is gone
 * and no half line of it shows under the page's head.
 */
@OptIn(ExperimentalFoundationApi::class)
object PageScroll : BringIntoViewSpec {
    override fun calculateScrollDistance(offset: Float, size: Float, containerSize: Float): Float =
        if (offset >= 0f && offset + size <= containerSize + 1f) 0f else offset - containerSize * 0.025f   // room for the focused card's lift
}
