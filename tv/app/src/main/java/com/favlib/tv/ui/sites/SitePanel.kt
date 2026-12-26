package com.favlib.tv.ui.sites

import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ImageSearch
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import com.favlib.tv.player.PanelHeader
import com.favlib.tv.player.PanelRow
import com.favlib.tv.player.PlayTools
import com.favlib.tv.player.PlayWatch
import com.favlib.tv.player.channelSection
import com.favlib.tv.player.toolSection
import com.favlib.tv.player.PanelShell
import com.favlib.tv.player.darkRow
import com.favlib.tv.player.pictureRows
import com.favlib.tv.player.playRows
import com.favlib.tv.player.soundRows
import com.favlib.tv.ui.menus.PanelPart

/** Another copy of the same video, for the panel's list. */
data class SiteCopy(val page: String, val title: String, val site: String, val detail: String)

/** ▲ in the site player: the same five sections as the main one. */
@Composable
internal fun BoxScope.SitePanel(
    w: PlayWatch, tools: PlayTools, channel: ChannelKeys?, close: () -> Unit, page: String, copies: List<SiteCopy>, speed: Float,
    onCopy: (SiteCopy) -> Unit, onSpeed: (Float) -> Unit, onSleep: (Int) -> Unit, onDark: () -> Unit, onWhatIs: () -> Unit,
) = PanelShell { part, first ->
    when (part) {
        PanelPart.PLAY -> {
            if (channel != null) channelSection(first, channel.next, channel.turnDown) { channel.stop(); close() }
            playRows(if (channel != null) Modifier else first, speed, onSpeed, onSleep)
            item(key = "h-more") { PanelHeader("أدوات") }
            darkRow(onDark)
        }
        PanelPart.SOUND -> soundRows(w, first)
        PanelPart.PICTURE -> pictureRows(w, first)
        PanelPart.MOMENTS -> toolSection(tools, first, close)
        PanelPart.THIS -> {
            item(key = "what") { PanelRow("وش هذا الفيديو؟", false, onWhatIs, first, sub = "يعرفه من صوره، تجريبي", icon = Icons.Filled.ImageSearch) }
            if (copies.any { it.page != page }) {
                item(key = "h-copies") { PanelHeader("المصادر   ${copies.size}") }
                itemsIndexed(copies, key = { i, c -> "c$i:" + c.page }) { _, c -> PanelRow(c.site, c.page == page, { onCopy(c) }, sub = c.detail) }
            }
        }
    }
}
