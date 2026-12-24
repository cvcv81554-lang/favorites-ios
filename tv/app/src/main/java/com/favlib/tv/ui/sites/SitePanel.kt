package com.favlib.tv.ui.sites

import com.favlib.tv.ui.theme.Fav
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Bedtime
import androidx.compose.material.icons.filled.ImageSearch
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import com.favlib.tv.player.PanelHeader
import com.favlib.tv.player.PanelRow
import com.favlib.tv.player.PlayTools
import com.favlib.tv.player.PlayWatch
import com.favlib.tv.player.channelSection
import com.favlib.tv.player.toolSection
import com.favlib.tv.player.comfortSections
import com.favlib.tv.player.sleepSection
import com.favlib.tv.player.speedSection
import com.favlib.tv.ui.components.tryFocus
import kotlinx.coroutines.delay

/** Another copy of the same video, for the panel's list. */
data class SiteCopy(val page: String, val title: String, val site: String, val detail: String)

/** ▲ in the site player: copies, speed, sound and picture, sleep timer, black screen, «وش هذا الفيديو؟». */
@Composable
internal fun BoxScope.SitePanel(
    w: PlayWatch, tools: PlayTools, channel: ChannelKeys?, close: () -> Unit, page: String, copies: List<SiteCopy>, speed: Float,
    onCopy: (SiteCopy) -> Unit, onSpeed: (Float) -> Unit, onSleep: (Int) -> Unit, onDark: () -> Unit, onWhatIs: () -> Unit,
) {
    val first = remember { FocusRequester() }
    LaunchedEffect(Unit) { delay(40); first.tryFocus() }
    Box(Modifier.fillMaxSize().background(Color(0x66000000)))
    LazyColumn(
        Modifier.align(Alignment.CenterStart).fillMaxHeight().width(460.dp).background(Fav.surface.copy(alpha = 0.96f)),
        contentPadding = PaddingValues(horizontal = 20.dp, vertical = 24.dp),
        verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        if (channel != null) channelSection(Modifier, channel.next, channel.turnDown) { channel.stop(); close() }
        item(key = "h-quick") { PanelHeader("الفيديو") }
        item(key = "dark") { PanelRow("تعتيم", false, onDark, Modifier.focusRequester(first), "يوقف الفيديو والشاشة سودا، وأي زر يرجّعه", Icons.Filled.Bedtime) }
        item(key = "what") { PanelRow("وش هذا الفيديو؟", false, onWhatIs, sub = "يعرفه من صوره (تجريبي)", icon = Icons.Filled.ImageSearch) }
        if (copies.any { it.page != page }) {
            item(key = "h-copies") { PanelHeader("النسخ (${copies.size})") }
            itemsIndexed(copies, key = { i, c -> "c$i:" + c.page }) { _, c ->
                PanelRow(c.site, c.page == page, { onCopy(c) }, sub = c.detail)
            }
        }
        toolSection(tools, close)
        speedSection(speed, onSpeed)
        comfortSections(w)
        sleepSection(onSleep)
    }
}
