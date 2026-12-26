@file:OptIn(ExperimentalTvMaterial3Api::class)

package com.favlib.tv.ui.clips

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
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
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.Icon
import androidx.tv.material3.Text
import com.favlib.tv.clips.ClipFeed
import com.favlib.tv.ui.theme.Radius
import com.favlib.tv.ui.theme.FavType
import com.favlib.tv.ui.openClipLine
import com.favlib.tv.ui.minutes
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.components.TimeBadge
import com.favlib.tv.ui.components.Fmt
import com.favlib.tv.data.Work
import com.favlib.tv.clips.FullWork
import com.favlib.tv.clips.ClipDeck
import androidx.compose.ui.window.DialogProperties
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.runtime.withFrameNanos
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Arrangement
import com.favlib.tv.clips.ClipSession
import com.favlib.tv.clips.Clips
import com.favlib.tv.data.Clip
import com.favlib.tv.data.Performer
import com.favlib.tv.ui.AppNav
import com.favlib.tv.ui.components.Dims
import com.favlib.tv.ui.components.MediaCard
import com.favlib.tv.ui.components.StatusBadge
import com.favlib.tv.ui.components.FocusMemory
import com.favlib.tv.ui.components.Shelf
import com.favlib.tv.ui.components.focusKey
import com.favlib.tv.ui.openClips
import com.favlib.tv.ui.rememberSnapshot
import com.favlib.tv.ui.theme.Fav
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/** Home row «مقاطع لك»: the week's digest on its days, then the first clips of the feed; OK opens the clips player there. */
@Composable
fun ClipsHomeRow(nav: AppNav, mem: FocusMemory? = null) {
    val ctx = LocalContext.current
    val repo = remember { Clips.repo(ctx) }
    val snap by rememberSnapshot()
    val phone = rememberPhoneClips()
    val marks by repo.marks.collectAsState()
    val list by produceState<List<Clip>>(emptyList(), snap, phone, marks) {
        value = withContext(Dispatchers.Default) { ClipFeed.build(clipInput(snap, phone, marks, limit = 10)) }
    }
    val digest = rememberDigest()
    if (list.isEmpty()) return
    val byId = remember(snap) { snap.performers.associateBy { it.id } }
    val w = Dims.card16x9
    val week = digest?.clips?.firstOrNull()?.copy(id = WEEK)
    Shelf(
        "مقاطع لك", listOfNotNull(week) + list, { it.id },
        subtitle = "إعلانات ومقاطع قصيرة على ذوقك",
        onAll = { nav.openClips(null) },
        allSize = w to w * 0.5625f,
    ) { c ->
        if (c.id == WEEK && digest != null) DigestCard(digest, nav, Modifier.focusKey(mem, "clip:$WEEK"), w)
        else ClipCard(c, byId, { nav.openClips(c.id) }, Modifier.focusKey(mem, "clip:${c.id}"), w)
    }
}
private const val WEEK = "week"

@Composable
private fun DigestCard(d: ClipDeck.Digest, nav: AppNav, modifier: Modifier, width: Dp) = MediaCard(
    d.clips.first().thumb, "خلاصة الأسبوع", listOf(Fmt.count(d.clips.size.toLong(), "مقطع واحد", "مقطعين", "مقاطع", "مقطع"), "لممثلاتك وما شفتها"),
    { nav.openClipLine(ClipSession.Line(d.clips, "خلاصة الأسبوع", handsFree = true)) }, modifier, width = width,
) { TimeBadge(com.favlib.tv.ui.watch.fmtTime(d.seconds.toDouble())) }

/** The work page: clips and trailers of its performers from around its release, or that name it. Nothing when there are none. */
@Composable
fun WorkClips(work: Work, nav: AppNav, mem: FocusMemory?) {
    val ctx = LocalContext.current
    val repo = remember { Clips.repo(ctx) }
    val snap by rememberSnapshot()
    val phone = rememberPhoneClips()
    val l by produceState<List<Clip>>(emptyList(), work.key, snap, phone) {
        value = withContext(Dispatchers.Default) { ClipDeck.around(work, clipInput(snap, phone, repo.marks.value)) }
    }
    if (l.isEmpty()) return
    val byId = remember(snap) { snap.performers.associateBy { it.id } }
    Shelf("مقاطع من وقته", l, { it.id }) { c ->
        ClipCard(c, byId, { nav.openClipLine(ClipSession.Line(from(l, c), "مقاطع من وقته")) }, Modifier.focusKey(mem, "cl:${c.id}"))
    }
}

/** «العمل كامل» was not sure: the nearest, with their pictures. */
@Composable
internal fun NearDialog(l: List<FullWork.Found>, byId: Map<String, Performer>, onPick: (FullWork.Found) -> Unit, onDismiss: () -> Unit) {
    val first = remember { FocusRequester() }
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        Column(Modifier.background(Fav.surface, Radius.panel).padding(horizontal = 24.dp, vertical = 20.dp)) {
            Text("أي واحد فيهم؟", style = FavType.section, color = Fav.text)
            Text("مو متأكد أيهم العمل الكامل، هذي الأقرب.", style = FavType.meta, color = Fav.muted)
            Row(Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(Dims.gap)) {
                l.forEachIndexed { i, f ->
                    val where = when (f) { is FullWork.InLibrary -> f.work.s.ifEmpty { "من مكتبتك" }; is FullWork.OnSite -> f.hit.site.name }
                    MediaCard(f.thumb, f.title, listOf(f.who.mapNotNull { byId[it]?.name }.take(2).joinToString("، "), where).filter { it.isNotEmpty() }, { onPick(f) },
                        if (i == 0) Modifier.focusRequester(first) else Modifier, width = 230.dp) {
                        val sec = when (f) { is FullWork.InLibrary -> f.work.minutes * 60; is FullWork.OnSite -> f.hit.durSec }
                        if (sec > 0) TimeBadge(com.favlib.tv.ui.watch.fmtTime(sec.toDouble()))
                    }
                }
            }
        }
        LaunchedEffect(Unit) { withFrameNanos { }; first.tryFocus() }
    }
}

@Composable
fun ClipCard(c: Clip, byId: Map<String, Performer>, onClick: () -> Unit, modifier: Modifier = Modifier, width: Dp = Dims.card16x9) {
    val names = c.who.mapNotNull { byId[it]?.name?.takeIf { n -> n.isNotEmpty() } }.take(2).joinToString("، ")
    MediaCard(
        c.thumb, names.ifEmpty { c.title.ifEmpty { "مقطع" } }, listOf(if (names.isEmpty()) "" else c.title), onClick, modifier, width = width,
    ) {
        Box(
            Modifier.align(Alignment.Center).size(34.dp).background(Fav.badgeBg, CircleShape),
            contentAlignment = Alignment.Center,
        ) { Icon(Icons.Filled.PlayArrow, contentDescription = null, tint = Color.White, modifier = Modifier.size(22.dp)) }
        StatusBadge(false, ClipFeed.sourceLabel(c.src))
    }
}
