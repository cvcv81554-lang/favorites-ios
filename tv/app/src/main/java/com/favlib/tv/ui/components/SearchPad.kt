@file:OptIn(ExperimentalTvMaterial3Api::class)

package com.favlib.tv.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Backspace
import androidx.compose.material.icons.filled.Search
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalLayoutDirection
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.dp
import androidx.tv.material3.ClickableSurfaceDefaults
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Surface
import androidx.tv.material3.Text
import com.favlib.tv.ui.theme.Fav

private const val LATIN = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
private const val DIGITS = "1234567890.-"
private const val ARABIC = "ابتثجحخدذرزسشصضطظعغفقكلمنهوي"

/**
 * On-screen keyboard for the remote (no IME, no text field stealing left/right).
 * Latin by default since most names are Latin; «ع» switches to Arabic letters.
 */
@Composable
fun SearchPad(
    query: String,
    onChange: (String) -> Unit,
    modifier: Modifier = Modifier,
    firstKey: FocusRequester? = null,
) {
    var arabic by rememberSaveable { mutableStateOf(false) }
    var digits by rememberSaveable { mutableStateOf(false) }
    // text written on the phone («ريموت الجوال») lands here whole
    val typed by androidx.compose.runtime.rememberUpdatedState(onChange)
    androidx.compose.runtime.DisposableEffect(Unit) {
        val pad: (String) -> Unit = { typed(it) }
        com.favlib.tv.ui.RemoteHands.pad = pad
        onDispose { if (com.favlib.tv.ui.RemoteHands.pad === pad) com.favlib.tv.ui.RemoteHands.pad = null }
    }
    Column(modifier.width(300.dp).background(Fav.surface, RoundedCornerShape(14.dp)).padding(14.dp)) {
        Row(
            Modifier.fillMaxWidth().height(44.dp).background(Fav.surface2, RoundedCornerShape(10.dp)).padding(horizontal = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Filled.Search, contentDescription = null, tint = Fav.muted, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(8.dp))
            Text(
                query.ifEmpty { "اكتب الاسم" },
                style = MaterialTheme.typography.titleMedium,
                color = if (query.isEmpty()) Fav.muted else Fav.text,
                maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
        }
        Spacer(Modifier.height(12.dp))
        val letters = if (digits) DIGITS else if (arabic) ARABIC else LATIN
        CompositionLocalProvider(LocalLayoutDirection provides if (arabic) LayoutDirection.Rtl else LayoutDirection.Ltr) {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                letters.chunked(7).forEachIndexed { r, row ->
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        row.forEachIndexed { c, ch ->
                            val m = if (r == 0 && c == 0 && firstKey != null) Modifier.focusRequester(firstKey) else Modifier
                            PadButton(ch.toString(), 33.dp, m) {
                                // Capitalise the first letter of each Latin word.
                                val start = query.isEmpty() || query.endsWith(" ")
                                onChange(query + if (!arabic && !start) ch.lowercaseChar() else ch)
                            }
                        }
                    }
                }
            }
        }
        Spacer(Modifier.height(8.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            PadButton("مسافة", 62.dp) { if (query.isNotEmpty() && !query.endsWith(" ")) onChange("$query ") }
            PadButton("", 46.dp, icon = Icons.AutoMirrored.Filled.Backspace) { onChange(query.dropLast(1)) }
            PadButton("مسح", 46.dp) { onChange("") }
            PadButton(if (arabic) "EN" else "ع", 46.dp) { arabic = !arabic; digits = false }
            PadButton(if (digits) (if (arabic) "ا ب" else "AB") else "123", 46.dp) { digits = !digits }
        }
    }
}

@Composable
private fun PadButton(
    label: String,
    width: Dp,
    modifier: Modifier = Modifier,
    icon: ImageVector? = null,
    onClick: () -> Unit,
) {
    Surface(
        onClick = onClick,
        modifier = modifier.size(width = width, height = 36.dp),
        shape = ClickableSurfaceDefaults.shape(RoundedCornerShape(8.dp)),
        colors = ClickableSurfaceDefaults.colors(
            containerColor = Fav.surface2,
            contentColor = Fav.text,
            focusedContainerColor = Fav.gold,
            focusedContentColor = Color.Black,
            pressedContainerColor = Fav.gold,
            pressedContentColor = Color.Black,
        ),
        scale = ClickableSurfaceDefaults.scale(focusedScale = 1.08f),
    ) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            if (icon != null) Icon(icon, contentDescription = "حذف", modifier = Modifier.size(18.dp))
            else Text(label, style = MaterialTheme.typography.labelLarge)
        }
    }
}
