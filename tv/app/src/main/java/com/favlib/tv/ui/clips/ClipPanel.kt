@file:OptIn(ExperimentalTvMaterial3Api::class)

package com.favlib.tv.ui.clips

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.PlaylistAdd
import androidx.compose.material.icons.automirrored.filled.PlaylistAddCheck
import androidx.compose.material.icons.automirrored.filled.PlaylistPlay
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.Bedtime
import androidx.compose.material.icons.filled.Bookmark
import androidx.compose.material.icons.filled.BookmarkBorder
import androidx.compose.material.icons.filled.FileCopy
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.MoreHoriz
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.PlayCircle
import androidx.compose.material.icons.filled.RepeatOne
import androidx.compose.material.icons.filled.Timer
import androidx.compose.material.icons.filled.ViewColumn
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.unit.dp
import androidx.tv.material3.ClickableSurfaceDefaults
import androidx.tv.material3.ExperimentalTvMaterial3Api
import androidx.tv.material3.Icon
import androidx.tv.material3.LocalContentColor
import androidx.tv.material3.MaterialTheme
import androidx.tv.material3.Surface
import androidx.tv.material3.Text
import com.favlib.tv.clips.ClipFeed
import com.favlib.tv.clips.ClipFocus
import com.favlib.tv.data.Clip
import com.favlib.tv.data.Performer
import com.favlib.tv.data.Work
import com.favlib.tv.player.SleepTimer
import com.favlib.tv.ui.components.ButtonLook
import com.favlib.tv.ui.components.LocalButtons
import com.favlib.tv.ui.components.tryFocus
import com.favlib.tv.ui.menus.MenuLine
import com.favlib.tv.ui.menus.MenuRow
import com.favlib.tv.ui.menus.Say
import com.favlib.tv.ui.theme.Fav

/** What the panel knows of the clip on the screen. */
internal class PanelFacts(
    val clip: Clip, val liked: Boolean, val saved: Boolean, val work: Work?, val people: List<Performer>,
    val copies: List<Clip>, /** «جلسة» offered for it. */ val sessions: List<ClipFocus>,
)
internal class PanelActions(
    val play: () -> Unit, val like: () -> Unit, val save: () -> Unit, val dark: () -> Unit, val full: () -> Unit,
    val session: (ClipFocus) -> Unit, val copy: (Clip) -> Unit, val queue: (Work) -> Unit, val page: (String) -> Unit, val performer: (String) -> Unit, val sleep: () -> Unit,
)

/** The big buttons (play / pause, like, save, black screen, the whole work) and «المزيد» with the rest beside them. */
@Composable
internal fun SidePanel(
    controller: ClipsController, f: PanelFacts, a: PanelActions,
    labels: Boolean, moreOpen: Boolean, onMore: () -> Unit, moreFocus: FocusRequester, playFocus: FocusRequester, modifier: Modifier = Modifier,
) {
    Row(modifier.padding(end = 34.dp, start = 12.dp), verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        if (moreOpen) MoreMenu(controller, f, a)
        Column(verticalArrangement = Arrangement.spacedBy(12.dp), horizontalAlignment = Alignment.End) {
            PanelButton(
                if (controller.userPaused) Icons.Filled.PlayArrow else Icons.Filled.Pause,
                if (controller.userPaused) "كمّل" else "وقّف", a.play, labels, Modifier.focusRequester(playFocus),
            )
            val look = f.clip.src == ClipFeed.GLIMPSE
            val moment = f.clip.src == ClipFeed.MOMENT
            if (!look && !moment) PanelButton(
                if (f.liked) Icons.Filled.Favorite else Icons.Filled.FavoriteBorder,
                if (f.liked) "عجبك" else "أعجبني", a.like, labels, tint = if (f.liked) Fav.rose else null,
            )
            if (!moment) PanelButton(
                if (f.saved) Icons.Filled.Bookmark else Icons.Filled.BookmarkBorder,
                if (look) Say.queue(f.saved) else if (f.saved) "محفوظ" else "احفظ", a.save, labels, tint = if (f.saved) Fav.gold else null,
            )
            PanelButton(Icons.Filled.Bedtime, "تعتيم", a.dark, labels)
            PanelButton(Icons.Filled.Movie, if (look) "شغّله كامل" else if (moment) "كمّل الفيديو" else "العمل كامل", a.full, labels)
            PanelButton(Icons.Filled.MoreHoriz, "المزيد", onMore, labels, Modifier.focusRequester(moreFocus))
        }
    }
}

/** «المزيد»: labelled rows; the first takes focus when it opens, Back closes it. */
@Composable
private fun MoreMenu(controller: ClipsController, f: PanelFacts, a: PanelActions) {
    val first = remember { FocusRequester() }
    LaunchedEffect(Unit) { withFrameNanos { }; first.tryFocus() }
    CompositionLocalProvider(LocalButtons provides ButtonLook.MENU) {
        Column(
            Modifier.width(330.dp).heightIn(max = 484.dp).background(Fav.surface.copy(alpha = 0.97f), RoundedCornerShape(20.dp)).padding(10.dp).verticalScroll(rememberScrollState()),
        ) {
            val sessions = f.sessions
            sessions.forEachIndexed { i, s -> MenuRow("جلسة ${s.title}", Icons.Filled.PlayCircle, if (i == 0) Modifier.focusRequester(first) else Modifier) { a.session(s) } }
            if (sessions.isNotEmpty()) MenuLine()
            MenuRow(
                if (controller.muted) "شغّل الصوت" else "اكتم الصوت", if (controller.muted) Icons.AutoMirrored.Filled.VolumeOff else Icons.AutoMirrored.Filled.VolumeUp,
                if (sessions.isEmpty()) Modifier.focusRequester(first) else Modifier,
            ) { controller.toggleMute() }
            if (!controller.handsFree) MenuRow(
                "تشغيل متواصل", if (controller.autoplay) Icons.AutoMirrored.Filled.PlaylistPlay else Icons.Filled.RepeatOne, value = if (controller.autoplay) "شغّال" else "يعيد المقطع",
            ) { controller.toggleAutoplay() }
            MenuRow("ثلاثة جنب بعض", Icons.Filled.ViewColumn, value = if (controller.wall) "شغّال" else "طافي") { controller.toggleWall() }
            MenuRow("مؤقت النوم", Icons.Filled.Timer, value = if (SleepTimer.mode == 1) "بعد ${SleepTimer.leftMin} د" else "طافي") { a.sleep() }
            val last = f.work != null || f.people.isNotEmpty() || f.copies.isNotEmpty()
            if (last) MenuLine()
            f.copies.firstOrNull()?.let { c ->
                MenuRow("نسخة ثانية", Icons.Filled.FileCopy, value = (ClipFeed.sourceLabel(c.src) + " " + c.handle).trim()) { a.copy(c) }
            }
            f.work?.let { w ->
                MenuRow(Say.queue(w.q), if (w.q) Icons.AutoMirrored.Filled.PlaylistAddCheck else Icons.AutoMirrored.Filled.PlaylistAdd) { a.queue(w) }
                MenuRow("صفحة العمل", Icons.Filled.Info) { a.page(w.key) }
            }
            for (p in f.people) MenuRow(p.name.ifEmpty { "ملفها" }, Icons.Filled.Person) { a.performer(p.id) }
        }
    }
}

/** Round 56 dp button; its label shows toward the centre of the screen while the panel has focus. */
@Composable
private fun PanelButton(
    icon: ImageVector,
    label: String,
    onClick: () -> Unit,
    showLabel: Boolean,
    modifier: Modifier = Modifier,
    tint: Color? = null,
) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        if (showLabel) {
            Text(
                label, style = MaterialTheme.typography.labelLarge, color = Color.White, maxLines = 1,
                modifier = Modifier.background(Color.Black.copy(alpha = 0.6f), RoundedCornerShape(8.dp))
                    .padding(horizontal = 10.dp, vertical = 4.dp),
            )
            Spacer(Modifier.width(10.dp))
        }
        Surface(
            onClick = onClick,
            modifier = modifier.size(56.dp),
            shape = ClickableSurfaceDefaults.shape(CircleShape),
            colors = ClickableSurfaceDefaults.colors(
                containerColor = Color.Black.copy(alpha = 0.5f),
                contentColor = Color.White,
                focusedContainerColor = Fav.focus,
                focusedContentColor = Fav.onFocus,
                pressedContainerColor = Fav.focus,
                pressedContentColor = Fav.onFocus,
            ),
            scale = ClickableSurfaceDefaults.scale(focusedScale = 1.1f),
        ) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Icon(icon, contentDescription = label, tint = tint ?: LocalContentColor.current, modifier = Modifier.size(28.dp))
            }
        }
    }
}

