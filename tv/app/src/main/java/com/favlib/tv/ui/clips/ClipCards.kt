@file:OptIn(ExperimentalTvMaterial3Api::class)

package com.favlib.tv.ui.clips

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.tv.material3.Border
import androidx.tv.material3.Card
import androidx.tv.material3.CardDefaults
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.Icon
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Text
import com.favlib.tv.clips.ClipFeed
import com.favlib.tv.clips.ClipSession
import com.favlib.tv.clips.ClipTab
import com.favlib.tv.clips.Clips
import com.favlib.tv.clips.FeedInput
import com.favlib.tv.data.Clip
import com.favlib.tv.data.Performer
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.CardShape
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.FavImage
import com.favlib.tv.ui.components.FocusMemory
import com.favlib.tv.ui.components.Shelf
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.openClips
import com.favlib.tv.ui.rememberSnapshot
import com.favlib.tv.ui.theme.Fav
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Home row «مقاطع لك»: the first clips of the feed; OK opens the clips player at that clip. */
@Composable
fun ClipsHomeRow(nav: AppNav, mem: FocusMemory? = null) {
    val ctx = LocalContext.current
    val repo = remember { Clips.repo(ctx) }
    val snap by rememberSnapshot()
    val synced by repo.phoneClips.collectAsState()
    val privateMedia by com.favlib.tv.cloud.Cloud.state.collectAsState()
    val phone = if (privateMedia.clips.isEmpty()) synced else privateMedia.clips + synced
    val marks by repo.marks.collectAsState()
    val list by produceState<List<Clip>>(emptyList(), snap, phone, marks) {
        val input = FeedInput(
            performers = snap.performers, works = snap.works, phone = phone, marks = marks,
            tab = ClipTab.ALL, failed = ClipSession.failed, seed = ClipSession.seed, limit = 10,
        )
        value = withContext(Dispatchers.Default) { ClipFeed.build(input) }
    }
    if (list.isEmpty()) return
    val byId = remember(snap) { snap.performers.associateBy { it.id } }
    val w = Dims.card16x9
    Shelf(
        "مقاطع لك", list, { it.id },
        subtitle = "إعلانات ومقاطع قصيرة على ذوقك",
        onAll = { nav.openClips(null) },
        allSize = w to w * 0.5625f,
    ) { c ->
        ClipCard(c, byId, { nav.openClips(c.id) }, Modifier.focusKey(mem, "clip:${c.id}"), w)
    }
}

@Composable
fun ClipCard(c: Clip, byId: Map<String, Performer>, onClick: () -> Unit, modifier: Modifier = Modifier, width: Dp = Dims.card16x9) {
    val h = width * 0.5625f
    Card(
        onClick = onClick,
        modifier = modifier.width(width),
        shape = CardDefaults.shape(CardShape),
        colors = CardDefaults.colors(
            containerColor = Fav.surface,
            contentColor = Fav.text,
            focusedContainerColor = Fav.surface2,
            focusedContentColor = Fav.text,
        ),
        scale = CardDefaults.scale(focusedScale = 1.05f),
        border = CardDefaults.border(focusedBorder = Border(border = BorderStroke(3.dp, Fav.gold), shape = CardShape)),
    ) {
        Box {
            FavImage(c.thumb, width, h, Modifier.size(width, h), alignment = Alignment.Center)
            Box(
                Modifier.align(Alignment.Center).size(34.dp).background(Color.Black.copy(alpha = 0.55f), CircleShape),
                contentAlignment = Alignment.Center,
            ) { Icon(Icons.Filled.PlayArrow, contentDescription = null, tint = Color.White, modifier = Modifier.size(22.dp)) }
            val src = ClipFeed.sourceLabel(c.src)
            if (src.isNotEmpty()) {
                Text(
                    src, style = MaterialTheme.typography.labelSmall, color = Fav.text,
                    modifier = Modifier.align(Alignment.TopStart).padding(6.dp)
                        .background(Color.Black.copy(alpha = 0.65f), RoundedCornerShape(6.dp))
                        .padding(horizontal = 6.dp, vertical = 1.dp),
                )
            }
        }
        Column(Modifier.padding(horizontal = 10.dp, vertical = 6.dp)) {
            val names = c.who.mapNotNull { byId[it]?.name?.takeIf { n -> n.isNotEmpty() } }.take(2).joinToString("، ")
            Text(
                names.ifEmpty { c.title.ifEmpty { "مقطع" } },
                style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis,
            )
            if (c.title.isNotEmpty() && names.isNotEmpty()) {
                Text(c.title, style = MaterialTheme.typography.bodySmall, color = Fav.muted, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}
