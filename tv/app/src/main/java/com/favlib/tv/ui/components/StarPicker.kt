package com.favlib.tv.ui.components

import com.favlib.tv.ui.theme.FavType
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.border
import androidx.compose.foundation.focusable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.tv.material3.Text
import com.favlib.tv.ui.theme.Fav

/** The stars themselves, as a line of any dialog: ◀ ▶ change them (direction follows RTL), number keys jump. */
@Composable
fun StarsRow(value: Double, step: Double, modifier: Modifier = Modifier, onOk: () -> Unit = {}, none: String = "بدون تقييم", onChange: (Double) -> Unit) {
    var focused by remember { mutableStateOf(false) }
    val rtl = LocalLayoutDirection.current == LayoutDirection.Rtl
    fun change(delta: Double) = onChange((value + delta).coerceIn(0.0, 5.0))
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        Row(
            modifier
                .onFocusChanged { focused = it.isFocused }
                .onKeyEvent { ev ->
                    if (ev.type != KeyEventType.KeyDown) return@onKeyEvent false
                    when (ev.key) {
                        Key.DirectionLeft -> { change(if (rtl) step else -step); true }
                        Key.DirectionRight -> { change(if (rtl) -step else step); true }
                        Key.DirectionCenter, Key.Enter, Key.NumPadEnter -> { onOk(); true }
                        Key.Zero, Key.NumPad0 -> { onChange(0.0); true }
                        Key.One, Key.NumPad1 -> { onChange(1.0); true }
                        Key.Two, Key.NumPad2 -> { onChange(2.0); true }
                        Key.Three, Key.NumPad3 -> { onChange(3.0); true }
                        Key.Four, Key.NumPad4 -> { onChange(4.0); true }
                        Key.Five, Key.NumPad5 -> { onChange(5.0); true }
                        else -> false
                    }
                }
                .focusable()
                .border(BorderStroke(2.5.dp, if (focused) Fav.focus else Color.Transparent), RoundedCornerShape(12.dp))
                .padding(horizontal = 18.dp, vertical = 12.dp),
            horizontalArrangement = Arrangement.Center,
        ) { Stars(value, 40.dp) }
        if (value > 0 || none.isNotEmpty()) Text(if (value <= 0.0) none else Fmt.one(value), style = FavType.number, color = if (value > 0) Fav.text else Fav.muted)
    }
}

/**
 * D-pad star rating: left/right change the value by [step] (direction follows RTL),
 * number keys 0–5 jump, OK saves. 0 removes the rating.
 */
@Composable
fun StarPickerDialog(
    title: String,
    initial: Double,
    onDismiss: () -> Unit,
    onSave: (Double) -> Unit,
    step: Double = 0.5,
) {
    var value by remember { mutableDoubleStateOf(initial.coerceIn(0.0, 5.0)) }
    val starsFocus = remember { FocusRequester() }

    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(
            Modifier.panel(460.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Text(title, style = FavType.section, color = Fav.text, maxLines = 2)
            Spacer(Modifier.height(18.dp))
            StarsRow(value, step, Modifier.focusRequester(starsFocus), onOk = { onSave(value) }) { value = it }
            Spacer(Modifier.height(4.dp))
            Text("يمين ويسار تغيّر، وOK يحفظ", style = FavType.meta, color = Fav.muted)
            Spacer(Modifier.height(20.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                FavButton("احفظ", { onSave(value) }, primary = true)
                if (initial > 0) FavButton("امسح التقييم", { onSave(0.0) })
                FavButton("إلغاء", onDismiss)
            }
        }
    }
    LaunchedEffect(Unit) { withFrameNanos { }; starsFocus.tryFocus() }
}
