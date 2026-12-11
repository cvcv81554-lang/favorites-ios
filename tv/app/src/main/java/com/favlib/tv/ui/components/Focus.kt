package com.favlib.tv.ui.components

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.focusGroup
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.Saver
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.ExperimentalComposeUiApi
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.focusProperties
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import kotlinx.coroutines.launch

/**
 * Remembers which item had focus on a screen so Back from a detail screen lands on the same card.
 * Plain (non-snapshot) fields on purpose: moving focus must not recompose every card.
 */
class FocusMemory(val restoreKey: String?) {
    var current: String? = restoreKey
    val requester = FocusRequester()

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
    val withReq = if (key == mem.restoreKey) this.focusRequester(mem.requester) else this
    return withReq.onFocusChanged { if (it.isFocused) mem.current = key }
}

/** Safe requestFocus (throws when the requester is not attached yet). */
fun FocusRequester.tryFocus(): Boolean = runCatching { requestFocus() }.isSuccess

/** Once [ready], restores remembered focus or focuses [initial]. */
@Composable
fun InitialFocus(mem: FocusMemory?, initial: FocusRequester?, ready: Boolean = true) {
    LaunchedEffect(ready) {
        if (!ready) return@LaunchedEffect
        withFrameNanos { }
        if (mem?.restore() == true) return@LaunchedEffect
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
