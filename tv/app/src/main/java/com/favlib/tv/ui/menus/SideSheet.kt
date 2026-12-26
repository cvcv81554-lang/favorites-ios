@file:OptIn(ExperimentalLayoutApi::class)

package com.favlib.tv.ui.menus

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.tv.material3.Text
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.theme.Fav
import com.favlib.tv.ui.theme.FavType
import kotlinx.coroutines.delay

/** «فلترة» of every page: sections of choices down the reading side, the buttons always in reach under them. */
@Composable
fun SideSheet(title: String, first: FocusRequester, onClose: () -> Unit, footer: @Composable RowScope.() -> Unit, content: LazyListScope.() -> Unit) {
    Dialog(onDismissRequest = onClose, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Box(Modifier.fillMaxSize()) {
            Column(Modifier.align(Alignment.CenterStart).width(470.dp).fillMaxHeight().background(Fav.surface)) {
                Text(title, style = FavType.section, color = Fav.text, modifier = Modifier.padding(start = 24.dp, top = 24.dp))
                LazyColumn(
                    Modifier.fillMaxWidth().weight(1f), contentPadding = PaddingValues(start = 24.dp, end = 24.dp, top = 14.dp, bottom = 16.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp), content = content,
                )
                Row(
                    Modifier.fillMaxWidth().padding(horizontal = 24.dp, vertical = 14.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically, content = footer,
                )
            }
        }
        LaunchedEffect(Unit) { delay(60); first.tryFocus() }
    }
}

/** One kind of filter; a gold dot when it is in use. The first choice of the row is where the arrows enter it. */
@Composable
fun SheetSection(title: String, active: Boolean, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(title, style = FavType.meta, color = Fav.muted)
            if (active) Box(Modifier.padding(start = 8.dp).size(8.dp).background(Fav.gold, CircleShape))
        }
        FlowRow(Modifier.offset(x = (-11).dp), horizontalArrangement = Arrangement.spacedBy(2.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) { content() }
    }
}
